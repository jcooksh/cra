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
