#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d2d1.h>
#include <dwrite_1.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <mutex>
#include <cwchar>
#include <algorithm>
#include <cmath>
#include <climits>
#include <string>
#include <vector>

#include "include/CraControls.h"

#pragma comment(lib, "dwrite.lib")
#pragma comment(lib, "d2d1.lib")
#pragma comment(lib, "windowscodecs.lib")

namespace {
RECT rect(CraControlRect r) { return RECT{r.x, r.y, r.x + r.width, r.y + r.height}; }

const wchar_t* controlFamily(int family) {
    switch (family) {
    case 1: return L"Consolas";
    case 2: return L"Cambria";
    default: return L"Segoe UI";
    }
}

HFONT attributedFont(int pixels, int weight, int family, bool underline = false, bool strikethrough = false) {
    return CreateFontW(-pixels, 0, 0, 0, weight, FALSE, underline, strikethrough, DEFAULT_CHARSET,
                       OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                       DEFAULT_PITCH, controlFamily(family));
}

using Microsoft::WRL::ComPtr;

IDWriteFactory* textFactory() {
    static const auto factory = [] {
        ComPtr<IDWriteFactory> result;
        DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                            reinterpret_cast<IUnknown **>(result.GetAddressOf()));
        return result;
    }();
    return factory.Get();
}

CraFontMetrics loadFontMetrics(int weight, int family) {
    auto *factory = textFactory();
    ComPtr<IDWriteGdiInterop> interop;
    ComPtr<IDWriteFont> face;
    LOGFONTW request{};
    request.lfWeight = weight;
    request.lfCharSet = DEFAULT_CHARSET;
    wcscpy_s(request.lfFaceName, controlFamily(family));
    if (!factory || FAILED(factory->GetGdiInterop(interop.GetAddressOf())) ||
        FAILED(interop->CreateFontFromLOGFONT(&request, face.GetAddressOf()))) return {};

    DWRITE_FONT_METRICS metrics{};
    face->GetMetrics(&metrics);
    const double em = metrics.designUnitsPerEm;
    if (!em) return {};
    return {metrics.ascent / em, -metrics.descent / em, metrics.lineGap / em,
            metrics.capHeight / em, metrics.xHeight / em};
}

COLORREF colour(uint32_t rgb) {
    return RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255);
}

void paintClose(HDC dc, RECT box, bool pressed, COLORREF color) {
    const int dx = pressed ? 1 : 0;
    const int x = (box.left + box.right) / 2 + dx;
    const int y = (box.top + box.bottom) / 2 + dx;
    const int radius = (box.bottom - box.top) / 5;
    HPEN pen = CreatePen(PS_SOLID, 1, color);
    if (!pen) return;
    HGDIOBJ previous = SelectObject(dc, pen);
    if (previous && previous != HGDI_ERROR) {
        MoveToEx(dc, x - radius, y - radius, nullptr);
        LineTo(dc, x + radius, y + radius);
        MoveToEx(dc, x + radius, y - radius, nullptr);
        LineTo(dc, x - radius, y + radius);
        SelectObject(dc, previous);
    }
    DeleteObject(pen);
}
} // namespace

CraFontMetrics craControlFontMetrics(int32_t weight, int32_t family) {
    // NSFont.Weight uses the seven GDI weights from light (300) to black (900).
    if (weight < 300 || weight > 900 || weight % 100 || family < 0 || family > 2) return {};
    struct Face { std::once_flag loaded; CraFontMetrics metrics{}; };
    static Face faces[3][7];
    Face& face = faces[family][(weight - 300) / 100];
    std::call_once(face.loaded, [&] { face.metrics = loadFontMetrics(weight, family); });
    return face.metrics;
}

uint32_t craControlColor(enum CraControlColor role) {
    int index = COLOR_WINDOWTEXT;
    switch (role) {
        case CraWindowBackground: index = COLOR_WINDOW; break;
        case CraLabelInk: break;
        case CraSeparator: index = COLOR_3DSHADOW; break;
        case CraSecondaryInk: index = COLOR_GRAYTEXT; break;
        case CraLinkInk: index = COLOR_HOTLIGHT; break;
        case CraSelectionFill: index = COLOR_HIGHLIGHT; break;
        case CraInactiveSelectionFill: index = COLOR_BTNFACE; break;
        case CraSelectionInk: index = COLOR_HIGHLIGHTTEXT; break;
    }
    const COLORREF color = GetSysColor(index);
    return (GetRValue(color) << 16) | (GetGValue(color) << 8) | GetBValue(color);
}

CraLabelSize craMeasureLabel(const uint16_t *text, int32_t fontPixels, int32_t wrapWidth, int32_t weight) {
    CraLabelSize result{};
    if (!text || fontPixels < 1) return result;
    HDC dc = GetDC(nullptr);
    if (!dc) return result;
    HFONT font = attributedFont(fontPixels, weight, false);
    if (font) {
        HGDIOBJ previous = SelectObject(dc, font);
        if (previous && previous != HGDI_ERROR) {
            const wchar_t *wide = reinterpret_cast<const wchar_t *>(text);
            SIZE size{};
            TEXTMETRICW metric{};
            if (wrapWidth > 0) {
                RECT bounds{0, 0, wrapWidth, 0};
                DrawTextW(dc, wide, -1, &bounds, DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
                result = CraLabelSize{bounds.right > wrapWidth ? wrapWidth : bounds.right, bounds.bottom};
            } else if (GetTextExtentPoint32W(dc, wide, static_cast<int>(wcslen(wide)), &size) && GetTextMetricsW(dc, &metric)) {
                result = CraLabelSize{size.cx, metric.tmHeight};
            }
            SelectObject(dc, previous);
        }
        DeleteObject(font);
    }
    ReleaseDC(nullptr, dc);
    return result;
}

namespace {
class ParagraphLayout {
public:
    ParagraphLayout(const uint16_t *text, CraParagraphStyle style) {
        using Microsoft::WRL::ComPtr;
        if (!text || style.fontSize < 1) return;
        const auto *wide = reinterpret_cast<const wchar_t *>(text);
        const size_t length = wcslen(wide);
        if (!length || length > INT_MAX) return;
        auto *factory = textFactory();
        if (!factory) return;

        ComPtr<IDWriteTextFormat> format;
        ComPtr<IDWriteTextLayout> layout;
        if (FAILED(factory->CreateTextFormat(controlFamily(style.monospaced != 0), nullptr,
                   static_cast<DWRITE_FONT_WEIGHT>(style.weight), DWRITE_FONT_STYLE_NORMAL,
                   DWRITE_FONT_STRETCH_NORMAL, static_cast<float>(style.fontSize), L"", format.GetAddressOf()))) return;
        if (style.lineLimit == 1 || style.width < 0)
            format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
        const float width = style.width < 0 ? static_cast<float>(INT_MAX) : static_cast<float>(std::max(1.0, style.width));
        if (FAILED(factory->CreateTextLayout(wide, static_cast<UINT32>(length), format.Get(), width,
                                            static_cast<float>(INT_MAX), layout.GetAddressOf()))) return;

        DWRITE_TEXT_METRICS metrics{};
        if (FAILED(layout->GetMetrics(&metrics)) || !metrics.lineCount) return;
        lines.resize(metrics.lineCount);
        UINT32 count = 0;
        if (FAILED(layout->GetLineMetrics(lines.data(), metrics.lineCount, &count))) {
            lines.clear();
            return;
        }
        if (style.lineLimit > 0) count = std::min(count, static_cast<UINT32>(style.lineLimit));
        truncated = count < lines.size();
        lines.resize(count);
        size = {style.width < 0 ? metrics.width : std::min(style.width, static_cast<double>(metrics.width)), 0, count};
        for (const auto &line : lines) size.height += line.height;
        if (count > 1) size.height += (count - 1) * style.spacing;
    }

    CraParagraphSize size{};
    std::vector<DWRITE_LINE_METRICS> lines;
    bool truncated = false;
};
} // namespace

CraParagraphSize craMeasureParagraph(const uint16_t *text, CraParagraphStyle style) {
    return ParagraphLayout(text, style).size;
}

void craPaintParagraph(void *rawDC, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                       CraParagraphStyle style, double scale, uint32_t foregroundRGB, int32_t alignment) {
    if (!rawDC || frame.width <= 0 || frame.height <= 0 || clip.width <= 0 || clip.height <= 0) return;
    const ParagraphLayout layout(text, style);
    if (layout.lines.empty()) return;
    HDC dc = static_cast<HDC>(rawDC);
    const int state = SaveDC(dc);
    if (!state) return;
    const RECT bounds = rect(frame);
    const RECT clipping = rect(clip);
    IntersectClipRect(dc, clipping.left, clipping.top, clipping.right, clipping.bottom);
    IntersectClipRect(dc, bounds.left, bounds.top, bounds.right, bounds.bottom);
    HFONT font = attributedFont(static_cast<int>(std::round(style.fontSize * scale)), style.weight, style.monospaced != 0);
    if (font) {
        HGDIOBJ previous = SelectObject(dc, font);
        if (previous && previous != HGDI_ERROR) {
            SetBkMode(dc, TRANSPARENT);
            SetTextColor(dc, colour(foregroundRGB));
            const UINT format = DT_SINGLELINE | DT_NOPREFIX |
                (alignment == 1 ? DT_CENTER : alignment == 2 ? DT_RIGHT : DT_LEFT) |
                (style.lineLimit > 0 ? DT_END_ELLIPSIS : 0);
            const auto *wide = reinterpret_cast<const wchar_t *>(text);
            double y = 0;
            size_t offset = 0;
            for (size_t index = 0; index < layout.lines.size(); ++index) {
                const auto &line = layout.lines[index];
                if (y * scale >= frame.height) break;
                const long top = frame.y + static_cast<long>(std::round(y * scale));
                const long bottom = frame.y + static_cast<long>(std::round((y + line.height) * scale));
                RECT box{bounds.left, top, bounds.right, bottom};
                const int chars = static_cast<int>(line.length - line.trailingWhitespaceLength);
                if (layout.truncated && index + 1 == layout.lines.size()) {
                    std::wstring tail(wide + offset, chars);
                    tail += L'\x2026';
                    DrawTextW(dc, tail.c_str(), static_cast<int>(tail.size()), &box, format | DT_VCENTER);
                } else if (chars > 0) {
                    DrawTextW(dc, wide + offset, chars, &box, format | DT_VCENTER);
                }
                offset += line.length;
                y += line.height + style.spacing;
            }
            SelectObject(dc, previous);
        }
        DeleteObject(font);
    }
    RestoreDC(dc, state);
}

void craPaintControl(void *rawDC, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                     int32_t fontPixels, uint32_t foregroundRGB, int32_t truncate,
                     int32_t alignment, enum CraControlButton button, int32_t pressed, int32_t closeIcon,
                     int32_t wraps, int32_t weight, int32_t enabled) {
    if (!rawDC || frame.width <= 0 || frame.height <= 0 || clip.width <= 0 || clip.height <= 0) return;
    HDC dc = static_cast<HDC>(rawDC);
    const int state = SaveDC(dc);
    if (!state) return;
    RECT clipping = rect(clip);
    if (IntersectClipRect(dc, clipping.left, clipping.top, clipping.right, clipping.bottom) != ERROR) {
        RECT bounds = rect(frame);
        const COLORREF ink = colour(foregroundRGB);
        const UINT state = (pressed ? DFCS_PUSHED : 0) | (enabled ? 0 : DFCS_INACTIVE);
        const bool pushButton = button == CraPushButton || button == CraDefaultPushButton;
        if (pushButton) {
            RECT box = bounds;
            if (button == CraDefaultPushButton) {
                const int border = std::max(1, MulDiv(fontPixels, 1, 13));
                for (int index = 0; index < border; ++index) {
                    FrameRect(dc, &box, GetSysColorBrush(COLOR_WINDOWFRAME));
                    InflateRect(&box, -1, -1);
                }
            }
            DrawFrameControl(dc, &box, DFC_BUTTON, DFCS_BUTTONPUSH | state);
            InflateRect(&bounds, -4, -1);
        } else if (button == CraCheckbox || button == CraCheckedCheckbox) {
            const int side = MulDiv(fontPixels, 15, 13);
            const LONG top = (bounds.top + bounds.bottom - side) / 2;
            RECT box{bounds.left, top, bounds.left + side, top + side};
            DrawFrameControl(dc, &box, DFC_BUTTON, DFCS_BUTTONCHECK | state |
                             (button == CraCheckedCheckbox ? DFCS_CHECKED : 0));
            bounds.left += side + MulDiv(fontPixels, 5, 13);
        }
        if (closeIcon) {
            paintClose(dc, bounds, pressed != 0, ink);
        } else if (text && fontPixels > 0) {
            HFONT font = attributedFont(fontPixels, weight, false);
            if (font) {
                HGDIOBJ previous = SelectObject(dc, font);
                if (previous && previous != HGDI_ERROR) {
                    SetBkMode(dc, TRANSPARENT);
                    SetTextColor(dc, ink);
                    if (pressed && pushButton) OffsetRect(&bounds, 1, 1);
                    UINT format = (wraps ? DT_WORDBREAK : DT_SINGLELINE | DT_VCENTER) | DT_NOPREFIX |
                                  (alignment == 1 ? DT_CENTER : alignment == 2 ? DT_RIGHT : DT_LEFT);
                    if (truncate) format |= DT_END_ELLIPSIS;
                    DrawTextW(dc, reinterpret_cast<const wchar_t *>(text), -1, &bounds, format);
                    SelectObject(dc, previous);
                }
                DeleteObject(font);
            }
        }
    }
    RestoreDC(dc, state);
}


namespace {
struct SizedRun {
    HFONT font = nullptr;
    int width = 0;
};

struct AttributedSize {
    int width = 0;
    int ascent = 0;
    int descent = 0;
};

int characterSpacing(float spacing) {
    return std::isfinite(spacing) ? static_cast<int>(std::lround(std::clamp(spacing, -2048.0f, 2048.0f))) : 0;
}

class AttributedLine {
public:
    AttributedLine(HDC dc, const wchar_t *s, const CraAttributedRun *runs, uint32_t count) {
        sized_.reserve(count);
        for (uint32_t i = 0; i < count; ++i) {
            const auto &run = runs[i];
            SizedRun sized{attributedFont(run.fontPixels, run.weight, run.family, run.underline != 0, run.strikethrough != 0)};
            if (sized.font) {
                HGDIOBJ previous = SelectObject(dc, sized.font);
                if (previous && previous != HGDI_ERROR) {
                    const int spacing = SetTextCharacterExtra(dc, characterSpacing(run.kern));
                    SIZE extent{};
                    TEXTMETRICW metric{};
                    if (GetTextExtentPoint32W(dc, s + run.offset, run.length, &extent) && GetTextMetricsW(dc, &metric)) {
                        sized.width = extent.cx;
                        size_.width += extent.cx;
                        if (metric.tmAscent > size_.ascent) size_.ascent = metric.tmAscent;
                        if (metric.tmDescent > size_.descent) size_.descent = metric.tmDescent;
                    }
                    if (spacing != INT_MIN) SetTextCharacterExtra(dc, spacing);
                    SelectObject(dc, previous);
                }
            }
            sized_.push_back(sized);
        }
    }

    AttributedLine(const AttributedLine &) = delete;
    AttributedLine &operator=(const AttributedLine &) = delete;

    ~AttributedLine() {
        for (const auto &sized : sized_) if (sized.font) DeleteObject(sized.font);
    }

    const AttributedSize &size() const { return size_; }
    const SizedRun &operator[](uint32_t i) const { return sized_[i]; }

private:
    std::vector<SizedRun> sized_;
    AttributedSize size_;
};

COLORREF blendedText(uint32_t argb, COLORREF background) {
    const unsigned alpha = argb >> 24;
    const unsigned inverse = 255 - alpha;
    const unsigned red = ((((argb >> 16) & 255) * alpha) + GetRValue(background) * inverse + 127) / 255;
    const unsigned green = ((((argb >> 8) & 255) * alpha) + GetGValue(background) * inverse + 127) / 255;
    const unsigned blue = (((argb & 255) * alpha) + GetBValue(background) * inverse + 127) / 255;
    return RGB(red, green, blue);
}
} // namespace

CraLabelSize craMeasureAttributedLabel(const uint16_t *s, const CraAttributedRun *runs, uint32_t count) {
    if (!s || !runs || !count) return CraLabelSize{};
    HDC dc = GetDC(nullptr);
    if (!dc) return CraLabelSize{};
    const AttributedLine line(dc, reinterpret_cast<const wchar_t *>(s), runs, count);
    ReleaseDC(nullptr, dc);
    return CraLabelSize{line.size().width, line.size().ascent + line.size().descent};
}

void craPaintAttributedLabel(void *rawDC, CraControlRect frame, CraControlRect clip, const uint16_t *s,
                             const CraAttributedRun *runs, uint32_t count, int32_t truncateTail, int32_t alignment) {
    if (!rawDC || !s || !runs || !count || frame.width <= 0 || frame.height <= 0 ||
        clip.width <= 0 || clip.height <= 0) return;
    HDC dc = static_cast<HDC>(rawDC);
    const int state = SaveDC(dc);
    if (!state) return;
    const RECT clipping = rect(clip);
    const RECT bounds = rect(frame);
    if (IntersectClipRect(dc, clipping.left, clipping.top, clipping.right, clipping.bottom) != ERROR &&
        IntersectClipRect(dc, bounds.left, bounds.top, bounds.right, bounds.bottom) != ERROR) {
        const auto *text = reinterpret_cast<const wchar_t *>(s);
        const AttributedLine line(dc, text, runs, count);
        const auto &size = line.size();
        const bool shortened = truncateTail && size.width > frame.width;
        const int y = bounds.top + (frame.height - size.ascent - size.descent) / 2 + size.ascent;
        const int space = frame.width > size.width ? frame.width - size.width : 0;
        int x = bounds.left + (alignment == 1 ? space / 2 : alignment == 2 ? space : 0);
        SetBkMode(dc, TRANSPARENT);
        SetTextAlign(dc, TA_LEFT | TA_BASELINE | TA_NOUPDATECP);
        const COLORREF sample = GetPixel(dc, bounds.left, bounds.top);
        const COLORREF background = sample == CLR_INVALID ? GetSysColor(COLOR_WINDOW) : sample;
        for (uint32_t i = 0; i < count && x < bounds.right; ++i) {
            const auto &run = runs[i];
            const auto &sized = line[i];
            if (!sized.font) continue;
            HGDIOBJ previous = SelectObject(dc, sized.font);
            if (!previous || previous == HGDI_ERROR) continue;
            SetTextColor(dc, blendedText(run.foregroundARGB, background));
            const auto *part = text + run.offset;
            SetTextCharacterExtra(dc, characterSpacing(run.kern));
            SIZE ellipsis{};
            const bool canEllipsize = shortened && GetTextExtentPoint32W(dc, L"\x2026", 1, &ellipsis);
            const int available = bounds.right - x;
            if (canEllipsize && sized.width > available - ellipsis.cx) {
                int fit = 0;
                SIZE unused{};
                if (available > ellipsis.cx &&
                    GetTextExtentExPointW(dc, part, run.length, available - ellipsis.cx, &fit, nullptr, &unused)) {
                    if (fit > 0 && fit < run.length && IS_HIGH_SURROGATE(part[fit - 1])) --fit;
                    if (fit > 0) {
                        TextOutW(dc, x, y, part, fit);
                        SIZE prefix{};
                        if (GetTextExtentPoint32W(dc, part, fit, &prefix)) x += prefix.cx;
                    }
                }
                TextOutW(dc, x, y, L"\x2026", 1);
                SelectObject(dc, previous);
                break;
            }
            TextOutW(dc, x, y, part, run.length);
            SelectObject(dc, previous);
            x += sized.width;
        }
    }
    RestoreDC(dc, state);
}


namespace {
class TextRasterApartment {
    const HRESULT status = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

public:
    ~TextRasterApartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    explicit operator bool() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

ID2D1Factory* textRasterFactory() {
    static const auto factory = [] {
        ComPtr<ID2D1Factory> result;
        D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, result.GetAddressOf());
        return result;
    }();
    return factory.Get();
}

D2D1_COLOR_F textColor(uint32_t argb) {
    return D2D1::ColorF(argb & 0xFFFFFF, static_cast<float>(argb >> 24) / 255);
}
DWRITE_TEXT_RANGE attributedRange(const CraAttributedRun &run, uint32_t textLength) {
    if (run.offset < 0 || run.length <= 0 || static_cast<uint32_t>(run.offset) >= textLength) return {};
    const auto offset = static_cast<uint32_t>(run.offset);
    return {offset, std::min(static_cast<uint32_t>(run.length), textLength - offset)};
}

ComPtr<IDWriteTextLayout> attributedTextLayout(const uint16_t *text, uint32_t textLength,
                                              const CraAttributedRun *runs, uint32_t runCount,
                                              float width, float height, int32_t alignment,
                                              bool truncateTail, bool wrapped) {
    auto *write = textFactory();
    if (!write || !text || !textLength || !runs || !runCount) return {};

    const auto &base = runs[0];
    ComPtr<IDWriteTextFormat> format;
    if (FAILED(write->CreateTextFormat(controlFamily(base.family), nullptr,
               static_cast<DWRITE_FONT_WEIGHT>(base.weight), DWRITE_FONT_STYLE_NORMAL,
               DWRITE_FONT_STRETCH_NORMAL, static_cast<float>(std::max(1, base.fontPixels)), L"",
               format.GetAddressOf()))) return {};
    ComPtr<IDWriteTextLayout> layout;
    if (FAILED(write->CreateTextLayout(reinterpret_cast<const wchar_t *>(text), textLength, format.Get(),
               width, height, layout.GetAddressOf()))) return {};

    switch (alignment) {
        case 1: layout->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER); break;
        case 2: layout->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_TRAILING); break;
        case 3: layout->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_JUSTIFIED); break;
        default: layout->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_LEADING); break;
    }
    layout->SetWordWrapping(wrapped ? DWRITE_WORD_WRAPPING_WRAP : DWRITE_WORD_WRAPPING_NO_WRAP);
    if (truncateTail) {
        const DWRITE_TRIMMING trimming{DWRITE_TRIMMING_GRANULARITY_CHARACTER, 0, 0};
        ComPtr<IDWriteInlineObject> ellipsis;
        if (SUCCEEDED(write->CreateEllipsisTrimmingSign(format.Get(), ellipsis.GetAddressOf()))) {
            layout->SetTrimming(&trimming, ellipsis.Get());
        }
    }

    ComPtr<IDWriteTextLayout1> expandedLayout;
    for (uint32_t n = 0; n < runCount; ++n) {
        const auto &run = runs[n];
        const auto range = attributedRange(run, textLength);
        if (!range.length) continue;
        if (run.family != base.family) layout->SetFontFamilyName(controlFamily(run.family), range);
        if (run.weight != base.weight) layout->SetFontWeight(static_cast<DWRITE_FONT_WEIGHT>(run.weight), range);
        if (run.fontPixels != base.fontPixels) layout->SetFontSize(static_cast<float>(std::max(1, run.fontPixels)), range);
        if (run.underline) layout->SetUnderline(TRUE, range);
        if (run.strikethrough) layout->SetStrikethrough(TRUE, range);
        if (run.kern != 0 && std::isfinite(run.kern) &&
            (expandedLayout || SUCCEEDED(layout.As(&expandedLayout)))) {
            expandedLayout->SetCharacterSpacing(0, run.kern, 0, range);
        }
    }
    return layout;
}
} // namespace

CraLabelSize craMeasureLayerText(const uint16_t *text, uint32_t textLength, const CraAttributedRun *runs, uint32_t runCount) {
    const float unbounded = static_cast<float>(INT_MAX);
    auto layout = attributedTextLayout(text, textLength, runs, runCount, unbounded, unbounded, 0, false, false);
    DWRITE_TEXT_METRICS metrics{};
    if (!layout || FAILED(layout->GetMetrics(&metrics)) ||
        !(metrics.widthIncludingTrailingWhitespace < unbounded && metrics.height < unbounded)) return {};
    return {static_cast<int32_t>(std::ceil(metrics.widthIncludingTrailingWhitespace)),
            static_cast<int32_t>(std::ceil(metrics.height))};
}

int32_t craRasterizeLayerText(uint8_t *bgra, uint32_t width, uint32_t height, const uint16_t *text,
                              uint32_t textLength, const CraAttributedRun *runs, uint32_t runCount,
                              int32_t alignment, int32_t truncateTail, int32_t wrapped) {
    if (!bgra || !width || !height || width > 4096 || height > 4096) return 0;
    auto *drawing = textRasterFactory();
    if (!drawing) return 0;
    auto layout = attributedTextLayout(text, textLength, runs, runCount, static_cast<float>(width),
                                       static_cast<float>(height), alignment, truncateTail != 0, wrapped != 0);
    if (!layout) return 0;
    const auto &base = runs[0];
    const TextRasterApartment apartment;
    if (!apartment) return 0;
    ComPtr<IWICImagingFactory> imaging;
    ComPtr<IWICBitmap> bitmap;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                               IID_PPV_ARGS(imaging.GetAddressOf()))) ||
        FAILED(imaging->CreateBitmap(width, height, GUID_WICPixelFormat32bppPBGRA,
                                     WICBitmapCacheOnLoad, bitmap.GetAddressOf()))) return 0;

    ComPtr<ID2D1RenderTarget> target;
    const auto properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_SOFTWARE, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,
        D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    if (FAILED(drawing->CreateWicBitmapRenderTarget(bitmap.Get(), properties, target.GetAddressOf()))) return 0;
    target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);

    ComPtr<ID2D1SolidColorBrush> ink;
    if (FAILED(target->CreateSolidColorBrush(textColor(base.foregroundARGB), ink.GetAddressOf()))) return 0;
    for (uint32_t n = 0; n < runCount; ++n) {
        const auto &run = runs[n];
        const auto range = attributedRange(run, textLength);
        if (!range.length) continue;
        if (run.foregroundARGB != base.foregroundARGB) {
            ComPtr<ID2D1SolidColorBrush> brush;
            if (FAILED(target->CreateSolidColorBrush(textColor(run.foregroundARGB), brush.GetAddressOf())) ||
                FAILED(layout->SetDrawingEffect(brush.Get(), range))) return 0;
        }
    }

    target->BeginDraw();
    target->Clear(D2D1::ColorF(0, 0.0f));
    target->DrawTextLayout(D2D1::Point2F(), layout.Get(), ink.Get(),
                           D2D1_DRAW_TEXT_OPTIONS_CLIP | D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    if (FAILED(target->EndDraw())) return 0;
    return SUCCEEDED(bitmap->CopyPixels(nullptr, width * 4, width * height * 4, bgra));
}
