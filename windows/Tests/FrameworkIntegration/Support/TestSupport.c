#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "TestSupport.h"

int testWindowIsVisibleOnPrimary(void *window) {
    MONITORINFO monitor = { sizeof(monitor) };
    return IsWindowVisible(window) && !IsIconic(window) && IsZoomed(window) &&
        GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONULL), &monitor) &&
        (monitor.dwFlags & MONITORINFOF_PRIMARY);
}
int testIsForeground(void *window) { return GetForegroundWindow() == window; }
int testShowPointer(void *window, int x, int y) {
    POINT p = {x, y};
    return ClientToScreen(window, &p) && SetCursorPos(p.x, p.y);
}
void *testWindowUnderPointer(void) {
    POINT point;
    return GetCursorPos(&point) ? GetAncestor(WindowFromPoint(point), GA_ROOT) : NULL;
}

static INPUT controlAndMiddleKey(unsigned index, BOOL release) {
    INPUT input = {0};
    if (index == 0) {
        input.type = INPUT_KEYBOARD;
        input.ki.wVk = VK_LCONTROL;
        input.ki.dwFlags = release ? KEYEVENTF_KEYUP : 0;
    } else {
        input.type = INPUT_MOUSE;
        input.mi.dwFlags = release ? MOUSEEVENTF_MIDDLEUP : MOUSEEVENTF_MIDDLEDOWN;
    }
    return input;
}

int testHoldInputState(void *window) {
    if (GetForegroundWindow() != window || GetAsyncKeyState(VK_CONTROL) < 0 ||
        GetAsyncKeyState(VK_MBUTTON) < 0 || !testShowPointer(window, 50, 50)) return 0;
    POINT cursor;
    if (!GetCursorPos(&cursor) || GetAncestor(WindowFromPoint(cursor), GA_ROOT) != window) return 0;
    INPUT input[] = {controlAndMiddleKey(0, FALSE), controlAndMiddleKey(1, FALSE)};
    UINT sent = SendInput(2, input, sizeof(INPUT));
    if (sent == 1) {
        INPUT up = controlAndMiddleKey(0, TRUE);
        SendInput(1, &up, sizeof(INPUT));
    }
    return sent == 2;
}

void testReleaseInputState(void) {
    INPUT input[] = {controlAndMiddleKey(1, TRUE), controlAndMiddleKey(0, TRUE)};
    SendInput(2, input, sizeof(INPUT));
}
void testSendInput(void *window, enum TestInput type, int x, int y) {
    UINT msg;
    WPARAM state = 0;
    switch (type) {
    case TestDown: msg = WM_LBUTTONDOWN; state = MK_LBUTTON; break;
    case TestDrag: msg = WM_MOUSEMOVE; state = MK_LBUTTON; break;
    case TestUp: msg = WM_LBUTTONUP; break;
    case TestDoubleClick: msg = WM_LBUTTONDBLCLK; state = MK_LBUTTON; break;
    case TestHorizontalWheel: {
        POINT p = {x, y};
        ClientToScreen(window, &p);
        x = p.x; y = p.y;
        msg = WM_MOUSEHWHEEL;
        state = MAKEWPARAM(0, WHEEL_DELTA);
        break;
    }
    default: msg = WM_MOUSEMOVE; break;
    }
    SendMessageW(window, msg, state, MAKELPARAM(x, y));
}
uint32_t testReadPixel(void *dc, int x, int y) {
    COLORREF c = GetPixel(dc, x, y);
    return c == CLR_INVALID ? UINT32_MAX :
        ((uint32_t)GetRValue(c) << 16) | ((uint32_t)GetGValue(c) << 8) | GetBValue(c);
}
void testDrawText(void *dc, const uint16_t *text, int x, int y, int fontHeight) {
    HFONT font = CreateFontW(-fontHeight, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH, L"Segoe UI");
    HGDIOBJ previous = SelectObject(dc, font);
    int oldMode = SetBkMode(dc, TRANSPARENT);
    COLORREF oldColor = SetTextColor(dc, GetSysColor(COLOR_WINDOWTEXT));
    TextOutW(dc, x, y, (LPCWSTR)text, lstrlenW((LPCWSTR)text));
    SetTextColor(dc, oldColor);
    SetBkMode(dc, oldMode);
    SelectObject(dc, previous);
    if (font) DeleteObject(font);
}

uintptr_t testWindowIcon(void *window, int small) {
    return (uintptr_t)SendMessageW(window, WM_GETICON, small ? ICON_SMALL : ICON_BIG, 0);
}

uint64_t testIconPixels(uintptr_t icon) {
    ICONINFO info = {0};
    if (!icon || !GetIconInfo((HICON)icon, &info)) return 0;
    uint64_t fingerprint = 0;
    BITMAP bitmap;
    if (info.hbmColor && GetObjectW(info.hbmColor, sizeof(bitmap), &bitmap) == sizeof(bitmap) &&
        bitmap.bmWidth > 0 && bitmap.bmWidth <= 256 && bitmap.bmHeight > 0 && bitmap.bmHeight <= 256) {
        BITMAPINFO format = {0};
        format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        format.bmiHeader.biWidth = bitmap.bmWidth;
        format.bmiHeader.biHeight = -bitmap.bmHeight;
        format.bmiHeader.biPlanes = 1;
        format.bmiHeader.biBitCount = 32;
        uint8_t pixels[256 * 256 * 4];
        HDC dc = GetDC(NULL);
        if (dc && GetDIBits(dc, info.hbmColor, 0, bitmap.bmHeight, pixels, &format, DIB_RGB_COLORS) == bitmap.bmHeight) {
            fingerprint = 14695981039346656037ULL;
            for (int i = 0; i < bitmap.bmWidth * bitmap.bmHeight * 4; ++i) {
                fingerprint ^= pixels[i];
                fingerprint *= 1099511628211ULL;
            }
        }
        if (dc) ReleaseDC(NULL, dc);
    }
    if (info.hbmMask) DeleteObject(info.hbmMask);
    if (info.hbmColor) DeleteObject(info.hbmColor);
    return fingerprint;
}

// Measure the selected physical font through GDI independently of AppKit's
// DirectWrite design metrics. A large em minimizes grid-fitting differences.
int testFontGeometry(int weight, int monospaced, double *ascent, double *descent, double *cap, double *xHeight) {
    const int em = 1024;
    HDC dc = CreateCompatibleDC(NULL);
    if (!dc) return 0;
    HFONT font = CreateFontW(-em, 0, 0, 0, weight, 0, 0, 0, DEFAULT_CHARSET,
                             OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH,
                             monospaced ? L"Consolas" : L"Segoe UI");
    HGDIOBJ old = font ? SelectObject(dc, font) : NULL;
    TEXTMETRICW text;
    GLYPHMETRICS h, x;
    const MAT2 identity = { { 0, 1 }, { 0, 0 }, { 0, 0 }, { 0, 1 } };
    int ok = old && old != HGDI_ERROR && GetTextMetricsW(dc, &text) &&
        GetGlyphOutlineW(dc, L'H', GGO_METRICS, &h, 0, NULL, &identity) != GDI_ERROR &&
        GetGlyphOutlineW(dc, L'x', GGO_METRICS, &x, 0, NULL, &identity) != GDI_ERROR;
    if (ok) {
        *ascent = (double)text.tmAscent / em;
        *descent = -(double)text.tmDescent / em;
        *cap = (double)h.gmptGlyphOrigin.y / em;
        *xHeight = (double)x.gmptGlyphOrigin.y / em;
    }
    if (old && old != HGDI_ERROR) SelectObject(dc, old);
    if (font) DeleteObject(font);
    DeleteDC(dc);
    return ok;
}
