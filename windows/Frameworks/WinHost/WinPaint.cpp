#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include "WinHost.h"

namespace {
class GraphicsSession {
    ULONG_PTR token = 0;
public:
    GraphicsSession() {
        Gdiplus::GdiplusStartupInput options;
        if (Gdiplus::GdiplusStartup(&token, &options, nullptr) != Gdiplus::Ok) token = 0;
    }
    ~GraphicsSession() { if (token) Gdiplus::GdiplusShutdown(token); }
    explicit operator bool() const { return token != 0; }
};

void roundedPath(Gdiplus::GraphicsPath &path, Gdiplus::RectF r, float radius) {
    float d = std::min(2 * radius, std::min(r.Width, r.Height));
    if (d <= 0) {
        path.AddRectangle(r);
        return;
    }
    path.AddArc(r.X, r.Y, d, d, 180, 90);
    path.AddArc(r.GetRight()-d, r.Y, d, d, 270, 90);
    path.AddArc(r.GetRight()-d, r.GetBottom()-d, d, d, 0, 90);
    path.AddArc(r.X, r.GetBottom()-d, d, d, 90, 90);
    path.CloseFigure();
}
}

void craPaintLayer(void *dc, CraRect rect, CraRect clip, double radius,
                   uint32_t fillARGB, uint32_t borderARGB, double borderWidth) {
    static GraphicsSession session;
    if (!session || !dc || rect.width <= 0 || rect.height <= 0 ||
        clip.width <= 0 || clip.height <= 0) return;
    Gdiplus::Graphics g(static_cast<HDC>(dc));
    g.SetPageUnit(Gdiplus::UnitPixel);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetClip(Gdiplus::RectF(float(clip.x), float(clip.y), float(clip.width), float(clip.height)));
    Gdiplus::RectF r(float(rect.x), float(rect.y), float(rect.width), float(rect.height));
    if (fillARGB >> 24) {
        Gdiplus::GraphicsPath path;
        roundedPath(path, r, float(radius));
        Gdiplus::SolidBrush fill{Gdiplus::Color(fillARGB)};
        g.FillPath(&fill, &path);
    }
    if (borderWidth > 0 && borderARGB >> 24) {
        float width = std::min(float(borderWidth), std::min(r.Width, r.Height));
        r.Inflate(-width/2, -width/2);
        Gdiplus::GraphicsPath path;
        roundedPath(path, r, std::max(0.0f, float(radius)-width/2));
        Gdiplus::Pen pen{Gdiplus::Color(borderARGB), width};
        g.DrawPath(&pen, &path);
    }
}


namespace {
LRESULT CALLBACK shadowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCHITTEST) return HTTRANSPARENT;
    if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcW(window, message, wparam, lparam);
}

struct ShadowPixels {
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ previous = nullptr;
    uint8_t *bits = nullptr;

    ShadowPixels(int width, int height) {
        dc = CreateCompatibleDC(nullptr);
        if (!dc) return;
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = width;
        info.bmiHeader.biHeight = -height;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        void *data = nullptr;
        bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
        if (!bitmap) return;
        previous = SelectObject(dc, bitmap);
        if (previous && previous != HGDI_ERROR) bits = static_cast<uint8_t *>(data);
    }

    ~ShadowPixels() {
        if (previous && previous != HGDI_ERROR) SelectObject(dc, previous);
        if (bitmap) DeleteObject(bitmap);
        if (dc) DeleteDC(dc);
    }
};

} // namespace

int craReadCursorImage(void *handle, CraCursorImage *image) {
    if (!handle || !image) return 0;
    ICONINFO icon{};
    if (!GetIconInfo(static_cast<HCURSOR>(handle), &icon)) return 0;
    BITMAP geometry{};
    const BOOL valid = GetObjectW(icon.hbmColor ? icon.hbmColor : icon.hbmMask, sizeof(geometry), &geometry) != 0;
    if (icon.hbmColor) DeleteObject(icon.hbmColor);
    if (icon.hbmMask) DeleteObject(icon.hbmMask);
    const int width = geometry.bmWidth;
    const int height = icon.hbmColor ? geometry.bmHeight : geometry.bmHeight / 2;
    if (!valid || width <= 0 || height <= 0 || width > 1024 || height > 1024) return 0;

    ShadowPixels surface(width, height);
    if (!surface.bits) return 0;
    const std::size_t count = std::size_t(width) * height;
    auto *words = reinterpret_cast<uint32_t *>(surface.bits);
    auto *black = static_cast<uint8_t *>(std::malloc(count * 4));
    if (!black) return 0;
    const auto paint = [&](uint32_t background) {
        std::fill_n(words, count, background);
        const BOOL painted = DrawIconEx(surface.dc, 0, 0, static_cast<HCURSOR>(handle), width, height,
                                        0, nullptr, DI_NORMAL);
        GdiFlush();
        return painted;
    };
    if (!paint(0xff000000)) { std::free(black); return 0; }
    std::memcpy(black, surface.bits, count * 4);
    if (!paint(0xffffffff)) { std::free(black); return 0; }
    for (std::size_t offset = 0; offset < count * 4; offset += 4) {
        const int difference = std::min({int(surface.bits[offset]) - black[offset],
                                         int(surface.bits[offset + 1]) - black[offset + 1],
                                         int(surface.bits[offset + 2]) - black[offset + 2]});
        const uint8_t alpha = static_cast<uint8_t>(std::clamp(255 - difference, 0, 255));
        black[offset + 3] = alpha;
        for (int channel = 0; channel < 3; ++channel)
            black[offset + channel] = std::min(black[offset + channel], alpha);
    }
    *image = {uint32_t(width), uint32_t(height), icon.xHotspot, icon.yHotspot, black};
    return 1;
}

void craFreeCursorImage(CraCursorImage *image) {
    if (!image) return;
    std::free(image->pixels);
    *image = {};
}

namespace {

void stretchShadow(uint8_t *output, int width, int height, const uint8_t *input, int sourceWidth, int sourceHeight) {
    const int64_t xStep = (int64_t(sourceWidth - 1) << 16) / std::max(1, width - 1);
    const int64_t yStep = (int64_t(sourceHeight - 1) << 16) / std::max(1, height - 1);
    for (int row = 0; row < height; ++row) {
        const int y = int(row * yStep >> 16);
        const int fy = int((row * yStep >> 8) & 255);
        const auto *top = input + y * sourceWidth * 4;
        const auto *bottom = y + 1 < sourceHeight ? top + sourceWidth * 4 : top;
        for (int col = 0; col < width; ++col) {
            const int x = int(col * xStep >> 16);
            const int fx = int((col * xStep >> 8) & 255);
            const int right = x + 1 < sourceWidth ? x + 1 : x;
            for (int channel = 0; channel < 4; ++channel) {
                const int first = (256 - fx) * top[x * 4 + channel] + fx * top[right * 4 + channel];
                const int second = (256 - fx) * bottom[x * 4 + channel] + fx * bottom[right * 4 + channel];
                *output++ = uint8_t(((256 - fy) * first + fy * second + 32768) >> 16);
            }
        }
    }
}
} // namespace

void *craWindowShadowCreate(void *rawHost) {
    const HWND host = static_cast<HWND>(rawHost);
    if (!host || GetWindowThreadProcessId(host, nullptr) != GetCurrentThreadId()) return nullptr;
    static const wchar_t name[] = L"CraPaletteDropShadow";
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSW descriptor{};
    descriptor.lpfnWndProc = shadowProc;
    descriptor.hInstance = instance;
    descriptor.lpszClassName = name;
    if (!RegisterClassW(&descriptor) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return nullptr;
    // Windows always puts an owned popup above its owner. Position this
    // utility popup directly behind the host explicitly instead.
    return CreateWindowExW(WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT,
                            name, L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, instance, nullptr);
}

int craWindowShadowPresent(void *rawShadow, void *rawHost, const uint8_t *pixels,
                           uint32_t sourceWidth, uint32_t sourceHeight, int32_t margin) {
    HWND shadow = static_cast<HWND>(rawShadow);
    HWND host = static_cast<HWND>(rawHost);
    if (!shadow || !host || !pixels || !sourceWidth || !sourceHeight ||
        sourceWidth > 512 || sourceHeight > 512 || margin < 0 || margin > 1536 ||
        GetWindowThreadProcessId(host, nullptr) != GetCurrentThreadId() ||
        GetWindowThreadProcessId(shadow, nullptr) != GetCurrentThreadId()) return 0;
    RECT frame{};
    if (!IsWindowVisible(host) || IsIconic(host) || !GetWindowRect(host, &frame)) {
        ShowWindow(shadow, SW_HIDE);
        return 0;
    }
    const int width = frame.right - frame.left + margin * 2;
    const int height = frame.bottom - frame.top + margin * 2;
    if (width <= 0 || height <= 0 || width > 4096 || height > 4096) return 0;
    ShadowPixels backing(width, height);
    if (!backing.bits) return 0;
    stretchShadow(backing.bits, width, height, pixels, int(sourceWidth), int(sourceHeight));
    POINT location{frame.left - margin, frame.top - margin};
    POINT zero{};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(shadow, nullptr, &location, &size, backing.dc, &zero, 0, &blend, ULW_ALPHA)) return 0;
    return SetWindowPos(shadow, host, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW) != 0;
}

int craWindowShadowMove(void *rawShadow, void *rawHost, int32_t margin) {
    HWND shadow = static_cast<HWND>(rawShadow);
    HWND host = static_cast<HWND>(rawHost);
    if (!shadow || !host) return 0;
    RECT frame{};
    if (!IsWindowVisible(host) || IsIconic(host) || !GetWindowRect(host, &frame)) {
        ShowWindow(shadow, SW_HIDE);
        return 0;
    }
    return SetWindowPos(shadow, host, frame.left - margin, frame.top - margin, 0, 0,
                        SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW) != 0;
}

void craWindowShadowClose(void *shadow) {
    if (shadow) DestroyWindow(static_cast<HWND>(shadow));
}

int craWindowShadowIsBehind(void *shadow, void *host) {
    if (!shadow || !host || !IsWindowVisible(static_cast<HWND>(shadow))) return 0;
    for (HWND next = GetWindow(static_cast<HWND>(host), GW_HWNDNEXT); next; next = GetWindow(next, GW_HWNDNEXT)) {
        if (next == shadow) return 1;
    }
    return 0;
}
