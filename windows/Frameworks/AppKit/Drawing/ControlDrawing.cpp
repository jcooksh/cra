#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <cwchar>

#include "include/CraControls.h"

namespace {
RECT rect(CraControlRect r) { return RECT{r.x, r.y, r.x + r.width, r.y + r.height}; }

HFONT labelFont(int pixels) {
    return CreateFontW(-pixels, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                       OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                       DEFAULT_PITCH, L"Segoe UI");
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

uint32_t craControlColor(enum CraControlColor role) {
    int index = COLOR_WINDOWTEXT;
    switch (role) {
        case CraWindowBackground: index = COLOR_WINDOW; break;
        case CraLabelInk: break;
        case CraSeparator: index = COLOR_3DSHADOW; break;
        case CraSecondaryInk: index = COLOR_GRAYTEXT; break;
        case CraLinkInk: index = COLOR_HOTLIGHT; break;
    }
    const COLORREF color = GetSysColor(index);
    return (GetRValue(color) << 16) | (GetGValue(color) << 8) | GetBValue(color);
}

CraLabelSize craMeasureLabel(const uint16_t *text, int32_t fontPixels) {
    CraLabelSize result{};
    if (!text || fontPixels < 1) return result;
    HDC dc = GetDC(nullptr);
    if (!dc) return result;
    HFONT font = labelFont(fontPixels);
    if (font) {
        HGDIOBJ previous = SelectObject(dc, font);
        if (previous && previous != HGDI_ERROR) {
            const wchar_t *wide = reinterpret_cast<const wchar_t *>(text);
            SIZE size{};
            TEXTMETRICW metric{};
            if (GetTextExtentPoint32W(dc, wide, static_cast<int>(wcslen(wide)), &size) && GetTextMetricsW(dc, &metric)) {
                result = CraLabelSize{size.cx, metric.tmHeight};
            }
            SelectObject(dc, previous);
        }
        DeleteObject(font);
    }
    ReleaseDC(nullptr, dc);
    return result;
}

void craPaintControl(void *rawDC, CraControlRect frame, CraControlRect clip, const uint16_t *text,
                     int32_t fontPixels, uint32_t foregroundRGB, int32_t truncate,
                     int32_t centered, int32_t bordered, int32_t pressed, int32_t closeIcon) {
    if (!rawDC || frame.width <= 0 || frame.height <= 0 || clip.width <= 0 || clip.height <= 0) return;
    HDC dc = static_cast<HDC>(rawDC);
    const int state = SaveDC(dc);
    if (!state) return;
    RECT clipping = rect(clip);
    if (IntersectClipRect(dc, clipping.left, clipping.top, clipping.right, clipping.bottom) != ERROR) {
        RECT bounds = rect(frame);
        const COLORREF ink = colour(foregroundRGB);
        if (bordered) {
            RECT button = bounds;
            DrawFrameControl(dc, &button, DFC_BUTTON, DFCS_BUTTONPUSH | (pressed ? DFCS_PUSHED : 0));
            InflateRect(&bounds, -4, -1);
        }
        if (closeIcon) {
            paintClose(dc, bounds, pressed != 0, ink);
        } else if (text && fontPixels > 0) {
            HFONT font = labelFont(fontPixels);
            if (font) {
                HGDIOBJ previous = SelectObject(dc, font);
                if (previous && previous != HGDI_ERROR) {
                    SetBkMode(dc, TRANSPARENT);
                    SetTextColor(dc, ink);
                    if (pressed && bordered) OffsetRect(&bounds, 1, 1);
                    UINT format = DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | (centered ? DT_CENTER : DT_LEFT);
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
