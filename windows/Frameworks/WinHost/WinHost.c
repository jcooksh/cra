#define WIN32_LEAN_AND_MEAN
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <windowsx.h>
#include <stdlib.h>
#include <math.h>
#include <limits.h>
#include "WinHost.h"

struct CraWindow {
    HWND hwnd;
    CraWindowCallback callback;
    void *context;
    BOOL tracking;
    BOOL creating;
    BOOL closing;
    CraWindow *next;
};

// Window lifetime and WM_QUIT belong to the thread that owns the HWNDs.
static __declspec(thread) unsigned windowCount;
static __declspec(thread) CraWindow *windows;
static __declspec(thread) HICON applicationLargeIcon, applicationSmallIcon;
static __declspec(thread) CraLastWindowClosedCallback lastWindowClosed;
static const wchar_t className[] = L"CraFrameworkWindow";
static const UINT_PTR timerID = 1;
enum { closeFromApp = WM_APP + 1 };

static void setWindowIcons(HWND hwnd, HICON largeIcon, HICON smallIcon) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG, (LPARAM)largeIcon);
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL, (LPARAM)smallIcon);
}

CraIconSize craApplicationIconSize(int smallIcon) {
    UINT dpi = GetDpiForSystem();
    return (CraIconSize){
        (uint32_t)GetSystemMetricsForDpi(smallIcon ? SM_CXSMICON : SM_CXICON, dpi),
        (uint32_t)GetSystemMetricsForDpi(smallIcon ? SM_CYSMICON : SM_CYICON, dpi)
    };
}

void *craCreateWindowIcon(const uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride) {
    if (!pixels || !width || !height || width > 256 || height > 256 || stride < width * 4) return NULL;

    BITMAPINFO bgra = {0};
    bgra.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bgra.bmiHeader.biWidth = (LONG)width;
    bgra.bmiHeader.biHeight = -(LONG)height;
    bgra.bmiHeader.biPlanes = 1;
    bgra.bmiHeader.biBitCount = 32;
    struct { BITMAPINFOHEADER header; RGBQUAD palette[2]; } monochrome = {0};
    monochrome.header = bgra.bmiHeader;
    monochrome.header.biBitCount = 1;
    monochrome.palette[1] = (RGBQUAD){255, 255, 255, 0};

    void *colorBits = NULL, *maskBits = NULL;
    HBITMAP color = CreateDIBSection(NULL, &bgra, DIB_RGB_COLORS, &colorBits, NULL, 0);
    HBITMAP mask = CreateDIBSection(NULL, (const BITMAPINFO *)&monochrome, DIB_RGB_COLORS, &maskBits, NULL, 0);
    HICON icon = NULL;
    if (color && mask && colorBits && maskBits) {
        const uint32_t maskStride = ((width + 31) / 32) * 4;
        ZeroMemory(maskBits, maskStride * height);
        for (uint32_t y = 0; y < height; ++y) {
            const uint8_t *rgba = pixels + (size_t)y * stride;
            uint8_t *dst = (uint8_t *)colorBits + y * width * 4;
            uint8_t *maskRow = (uint8_t *)maskBits + y * maskStride;
            for (uint32_t x = 0; x < width; ++x, rgba += 4, dst += 4) {
                dst[0] = rgba[2];
                dst[1] = rgba[1];
                dst[2] = rgba[0];
                dst[3] = rgba[3];
                if (!rgba[3]) maskRow[x / 8] |= (uint8_t)(0x80 >> (x % 8));
            }
        }
        ICONINFO info = {0};
        info.fIcon = TRUE;
        info.hbmMask = mask;
        info.hbmColor = color;
        icon = CreateIconIndirect(&info);
    }
    if (mask) DeleteObject(mask);
    if (color) DeleteObject(color);
    return icon;
}

void craDestroyWindowIcon(void *icon) { if (icon) DestroyIcon((HICON)icon); }

void craSetApplicationIcons(void *largeIcon, void *smallIcon) {
    HICON previousLarge = applicationLargeIcon, previousSmall = applicationSmallIcon;
    applicationLargeIcon = (HICON)largeIcon;
    applicationSmallIcon = (HICON)smallIcon;
    for (CraWindow *window = windows; window; window = window->next) {
        setWindowIcons(window->hwnd, applicationLargeIcon, applicationSmallIcon);
    }
    if (previousLarge != applicationLargeIcon) craDestroyWindowIcon(previousLarge);
    if (previousSmall != applicationSmallIcon) craDestroyWindowIcon(previousSmall);
}

// TPM_RETURNCMD returns an item ID in BOOL, which Swift otherwise imports as Bool.
int32_t craTrackPopupMenu(void *menu, void *owner, int32_t x, int32_t y) {
    return TrackPopupMenuEx((HMENU)menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, x, y, (HWND)owner, NULL);
}

void *craSaveDialogOwner(void *requested) {
    HWND active = GetActiveWindow();
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == requested && IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    if (requested) return NULL;
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == active && IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    for (CraWindow *window = windows; window; window = window->next) {
        if (IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    return NULL;
}

static CraWindow *findApplicationWindow(HWND hwnd) {
    if (!hwnd) return NULL;
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == hwnd) return window;
    }
    return NULL;
}

struct ApplicationWindowVisit {
    CraApplicationWindowVisitor visit;
    void *context;
};

static BOOL CALLBACK visitApplicationWindow(HWND hwnd, LPARAM parameter) {
    struct ApplicationWindowVisit *request = (struct ApplicationWindowVisit *)parameter;
    if (findApplicationWindow(hwnd)) {
        request->visit(request->context, hwnd, IsWindowVisible(hwnd) && !IsIconic(hwnd));
    }
    return TRUE;
}

void craVisitApplicationWindows(CraApplicationWindowVisitor visit, void *context) {
    struct ApplicationWindowVisit request = {visit, context};
    if (visit) EnumWindows(visitApplicationWindow, (LPARAM)&request);
}

void *craForegroundApplicationWindow(void) {
    HWND foreground = GetForegroundWindow();
    if (!foreground || GetActiveWindow() != foreground) return NULL;
    // Include native dialogs owned by a Cra window, without treating an
    // unrelated HWND in the process as one of the app's windows.
    for (HWND hwnd = foreground; hwnd; hwnd = GetWindow(hwnd, GW_OWNER)) {
        if (findApplicationWindow(hwnd) && IsWindowVisible(hwnd) && !IsIconic(hwnd)) return hwnd;
    }
    return NULL;
}

int craActivateApplicationWindow(void *requested) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->closing || !IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd)) return 0;
    if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    if (!findApplicationWindow(hwnd)) return 0;
    return SetForegroundWindow(hwnd);
}

int craSetApplicationWindowMenu(void *requested, void *menu) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->closing || !SetMenu(hwnd, (HMENU)menu)) return 0;
    DrawMenuBar(hwnd);
    return 1;
}

static CraHostEvent eventFor(HWND hwnd, enum CraEvent kind) {
    CraHostEvent e = {0};
    RECT client;
    POINT bottomLeft;
    e.kind = kind;
    e.scale = GetDpiForWindow(hwnd) / 96.0;
    if (e.scale <= 0) e.scale = 1;
    GetClientRect(hwnd, &client);
    bottomLeft.x = 0;
    bottomLeft.y = client.bottom;
    ClientToScreen(hwnd, &bottomLeft);
    e.width = client.right / e.scale;
    e.height = client.bottom / e.scale;
    e.screenX = bottomLeft.x / e.scale;
    e.screenY = (GetSystemMetrics(SM_CYSCREEN) - bottomLeft.y) / e.scale;
    e.shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
    e.visible = IsWindowVisible(hwnd) && !IsIconic(hwnd);
    e.active = e.visible && GetForegroundWindow() == hwnd;
    return e;
}

static int emitAt(CraWindow *w, enum CraEvent kind, POINT p, double dx, double dy) {
    CraHostEvent e = eventFor(w->hwnd, kind);
    e.x = p.x / e.scale;
    e.y = e.height - p.y / e.scale;
    e.wheelX = dx;
    e.wheelY = dy;
    return w->callback(w, &e, w->context);
}

static void setCursorKind(int kind) {
    LPCWSTR shape = kind == CraHorizontalResize ? IDC_SIZEWE :
                    kind == CraVerticalResize ? IDC_SIZENS : IDC_ARROW;
    SetCursor(LoadCursorW(NULL, shape));
}

static int tryMenuShortcut(CraWindow *window, UINT key, LPARAM details) {
    HWND hwnd = window->hwnd;
    if (window->creating || window->closing || !GetMenu(hwnd) ||
        GetForegroundWindow() != hwnd || GetFocus() != hwnd ||
        !(GetKeyState(VK_CONTROL) & 0x8000) || (GetKeyState(VK_RMENU) & 0x8000) ||
        (GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000) ||
        ((uint32_t)details & (1u << 30))) return 0;

    // Resolve the base key using the current layout without changing its
    // dead-key state. Report Shift and Alt separately from the base key.
    const BYTE state[256] = {0};
    WCHAR character[4];
    UINT scan = ((uint32_t)details >> 16) & 0xff;
    const UINT preserveKeyboardState = 1u << 2;
    int length = ToUnicodeEx(key, scan, state, character, ARRAYSIZE(character),
                             preserveKeyboardState, GetKeyboardLayout(0));
    if (length != 1 || character[0] < 0x20 || character[0] == 0x7f) return 0;

    CraHostEvent event = {0};
    event.kind = CraMenuShortcut;
    event.menuKey = character[0];
    event.shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
    event.menuAlt = (GetKeyState(VK_MENU) & 0x8000) != 0;
    return window->callback(window, &event, window->context);
}

static LRESULT CALLBACK windowProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    CraWindow *w = (CraWindow *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        w = ((CREATESTRUCTW *)lp)->lpCreateParams;
        w->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)w);
    }
    if (!w) return DefWindowProcW(hwnd, msg, wp, lp);
    switch (msg) {
    case WM_SIZE:
    case WM_MOVE:
    case WM_SHOWWINDOW:
    case WM_ACTIVATE: {
        CraHostEvent e = eventFor(hwnd, msg == WM_ACTIVATE ? CraActive : CraGeometry);
        if (msg == WM_ACTIVATE) e.active = e.visible && LOWORD(wp) != WA_INACTIVE;
        w->callback(w, &e, w->context);
        break;
    }
    case WM_SETTINGCHANGE:
    case WM_SYSCOLORCHANGE:
    case WM_THEMECHANGED: {
        CraHostEvent e = eventFor(hwnd, CraAppearanceChanged);
        w->callback(w, &e, w->context);
        break;
    }
    case WM_ACTIVATEAPP: {
        CraHostEvent e = eventFor(hwnd, CraApplicationActivation);
        w->callback(w, &e, w->context);
        break;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
        if (tryMenuShortcut(w, (UINT)wp, lp)) return 0;
        break;
    case WM_INITMENUPOPUP:
    case WM_MENUCOMMAND: {
        CraHostEvent e = {0};
        e.kind = msg == WM_INITMENUPOPUP ? CraMenuPopup : CraMenuCommand;
        e.menu = (void *)(msg == WM_INITMENUPOPUP ? wp : lp);
        e.menuIndex = msg == WM_MENUCOMMAND ? (unsigned)wp : 0;
        if (w->callback(w, &e, w->context)) return 0;
        break;
    }
    case WM_DPICHANGED: {
        RECT *r = (RECT *)lp;
        SetWindowPos(hwnd, NULL, r->left, r->top, r->right-r->left, r->bottom-r->top,
                     SWP_NOACTIVATE | SWP_NOZORDER);
        return 0;
    }
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC screen = BeginPaint(hwnd, &ps);
        if (!IsRectEmpty(&ps.rcPaint)) {
            RECT bounds;
            GetClientRect(hwnd, &bounds);
            HDC mem = CreateCompatibleDC(screen);
            HBITMAP bitmap = mem ? CreateCompatibleBitmap(screen, bounds.right, bounds.bottom) : NULL;
            HDC target = bitmap ? mem : screen;
            HGDIOBJ old = bitmap ? SelectObject(mem, bitmap) : NULL;
            CraHostEvent e = eventFor(hwnd, CraPaint);
            FillRect(target, &bounds, GetSysColorBrush(COLOR_WINDOW));
            e.dc = target;
            w->callback(w, &e, w->context);
            if (bitmap) {
                RECT r = ps.rcPaint;
                BitBlt(screen, r.left, r.top, r.right-r.left, r.bottom-r.top,
                       mem, r.left, r.top, SRCCOPY);
                SelectObject(mem, old);
                DeleteObject(bitmap);
            }
            if (mem) DeleteDC(mem);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_MOUSEMOVE:
    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK:
    case WM_LBUTTONUP: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        if (!w->tracking) {
            TRACKMOUSEEVENT track = {sizeof(track), TME_LEAVE, hwnd, 0};
            w->tracking = TrackMouseEvent(&track);
        }
        enum CraEvent k = CraPointerMove;
        if (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONDBLCLK) {
            SetCapture(hwnd);
            k = msg == WM_LBUTTONDBLCLK ? CraPointerDouble : CraPointerDown;
        } else if (msg == WM_LBUTTONUP) {
            k = CraPointerUp;
        }
        setCursorKind(emitAt(w, k, p, 0, 0));
        if (msg == WM_LBUTTONUP && GetCapture() == hwnd) ReleaseCapture();
        return 0;
    }
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &p);
        double steps = GET_WHEEL_DELTA_WPARAM(wp) / (double)WHEEL_DELTA;
        emitAt(w, CraWheel, p, msg == WM_MOUSEHWHEEL ? steps : 0,
               msg == WM_MOUSEWHEEL ? steps : 0);
        return 0;
    }
    case WM_SETCURSOR:
        if (LOWORD(lp) == HTCLIENT) {
            POINT p;
            GetCursorPos(&p);
            ScreenToClient(hwnd, &p);
            setCursorKind(emitAt(w, CraQueryCursor, p, 0, 0));
            return TRUE;
        }
        break;
    case WM_MOUSELEAVE:
    case WM_CAPTURECHANGED:
    case WM_CANCELMODE: {
        CraHostEvent e = eventFor(hwnd, msg == WM_MOUSELEAVE ? CraPointerLeave : CraPointerCancel);
        if (msg == WM_MOUSELEAVE) w->tracking = FALSE;
        w->callback(w, &e, w->context);
        break;
    }
    case WM_TIMER:
        if (wp == timerID) {
            CraHostEvent e = eventFor(hwnd, CraTimer);
            w->callback(w, &e, w->context);
            return 0;
        }
        if (craDisplayLinkDispatch(hwnd, wp)) return 0;
        break;
    case WM_CLOSE:
    case closeFromApp: {
        if (w->creating || w->closing) return 0;
        w->closing = TRUE;
        if (msg == WM_CLOSE) {
            CraHostEvent request = eventFor(hwnd, CraCloseRequested);
            if (!w->callback(w, &request, w->context)) {
                w->closing = FALSE;
                return 0;
            }
        }
        CraHostEvent notification = eventFor(hwnd, CraWillClose);
        w->callback(w, &notification, w->context);
        DestroyWindow(hwnd);
        return 0;
    }
    case WM_DESTROY: {
        craDisplayLinkStopWindow(hwnd);
        CraHostEvent e = eventFor(hwnd, CraClosed);
        if (!w->creating) {
            CraWindow **link = &windows;
            while (*link && *link != w) link = &(*link)->next;
            if (*link) *link = w->next;
            if (applicationLargeIcon || applicationSmallIcon) setWindowIcons(hwnd, NULL, NULL);
            w->callback(w, &e, w->context);
            if (--windowCount == 0) {
                if (lastWindowClosed) lastWindowClosed();
                else PostQuitMessage(0);
            }
        }
        return 0;
    }
    case WM_NCDESTROY:
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        if (!w->creating) free(w);
        break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

CraWindow *craWindowCreate(const uint16_t *title, CraWindowCallback callback, void *context) {
    if (!callback) return NULL;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW wc = {0};
    wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = windowProc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = className;
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return NULL;
    CraWindow *w = calloc(1, sizeof(*w));
    if (!w) return NULL;
    w->creating = TRUE;
    w->callback = callback;
    w->context = context;
    HWND hwnd = CreateWindowExW(0, className, (LPCWSTR)title, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
        GetSystemMetrics(SM_CXSCREEN)/8, GetSystemMetrics(SM_CYSCREEN)/8,
        GetSystemMetrics(SM_CXSCREEN)*3/4, GetSystemMetrics(SM_CYSCREEN)*3/4,
        NULL, NULL, wc.hInstance, w);
    if (!hwnd) { free(w); return NULL; }
    w->creating = FALSE;
    w->next = windows;
    windows = w;
    ++windowCount;
    if (applicationLargeIcon || applicationSmallIcon)
        setWindowIcons(hwnd, applicationLargeIcon, applicationSmallIcon);
    return w;
}

void craWindowShow(CraWindow *w, int maximized) {
    ShowWindow(w->hwnd, maximized ? SW_MAXIMIZE : SW_SHOWNORMAL);
    SetForegroundWindow(w->hwnd);
    UpdateWindow(w->hwnd);
}
void craWindowOrderFront(CraWindow *w, int activate) {
    if (activate) {
        ShowWindow(w->hwnd, IsIconic(w->hwnd) ? SW_RESTORE : SW_SHOW);
        SetForegroundWindow(w->hwnd);
    } else {
        SetWindowPos(w->hwnd, HWND_TOP, 0, 0, 0, 0,
                     SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    }
    CraHostEvent e = eventFor(w->hwnd, CraActive);
    w->callback(w, &e, w->context);
    UpdateWindow(w->hwnd);
}

void craWindowHide(CraWindow *w) {
    ShowWindow(w->hwnd, SW_HIDE);
    CraHostEvent e = eventFor(w->hwnd, CraActive);
    w->callback(w, &e, w->context);
}

void craWindowSetTitle(CraWindow *w, const uint16_t *title) {
    SetWindowTextW(w->hwnd, (LPCWSTR)title);
}

void craWindowSetContentFrame(CraWindow *w, CraRect frame) {
    const DWORD dpi = GetDpiForWindow(w->hwnd);
    const double scale = dpi / 96.0;
    const double width = round(frame.width * scale), height = round(frame.height * scale);
    if (!(width > 0 && height > 0)) return;

    RECT insets = {0};
    const DWORD style = (DWORD)GetWindowLongPtrW(w->hwnd, GWL_STYLE);
    const DWORD exStyle = (DWORD)GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    if (!AdjustWindowRectExForDpi(&insets, style, FALSE, exStyle, dpi)) return;

    const double x = round(frame.x * scale) + insets.left;
    const double y = round(GetSystemMetrics(SM_CYSCREEN) - (frame.y + frame.height) * scale) + insets.top;
    const double outerWidth = width + insets.right - insets.left;
    const double outerHeight = height + insets.bottom - insets.top;
    if (!(x >= INT_MIN && x <= INT_MAX && y >= INT_MIN && y <= INT_MAX) ||
        !(outerWidth <= INT_MAX && outerHeight <= INT_MAX)) return;
    SetWindowPos(w->hwnd, NULL, (int)x, (int)y, (int)outerWidth, (int)outerHeight,
                 SWP_NOACTIVATE | SWP_NOZORDER);
}

void *craWindowHandle(CraWindow *w) { return w->hwnd; }
void craWindowClose(CraWindow *w) { PostMessageW(w->hwnd, closeFromApp, 0, 0); }
void craWindowInvalidate(CraWindow *w) { InvalidateRect(w->hwnd, NULL, FALSE); }
void craWindowSetTimer(CraWindow *w, unsigned ms) { SetTimer(w->hwnd, timerID, ms, NULL); }
void craWindowStopTimer(CraWindow *w) { KillTimer(w->hwnd, timerID); }

// These two libdispatch entry points are also used by Swift CoreFoundation on
// Windows to wait for main-queue work alongside Win32 messages.
__declspec(dllimport) HANDLE _dispatch_get_main_queue_handle_4CF(void);
__declspec(dllimport) void _dispatch_main_queue_callback_4CF(void *);

void craSetLastWindowClosedCallback(CraLastWindowClosedCallback callback) { lastWindowClosed = callback; }
void craQuitEventLoop(void) { PostQuitMessage(0); }

int craRunEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait) {
    HANDLE mainQueue = _dispatch_get_main_queue_handle_4CF();
    if (!mainQueue || mainQueue == INVALID_HANDLE_VALUE || !foundationDeadline) return -1;
    for (;;) {
        DWORD timeout = foundationDeadline();
        DWORD ready = MsgWaitForMultipleObjectsEx(1, &mainQueue, 0, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        // A poll that finds work immediately is still the same active pass.
        if (ready == WAIT_TIMEOUT && timeout > 0) {
            if (observeWait) observeWait(0);
            ready = MsgWaitForMultipleObjectsEx(1, &mainQueue, timeout, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            if (ready != WAIT_FAILED && observeWait) observeWait(1);
        }
        if (ready == WAIT_FAILED) return -1;
        if (ready == WAIT_OBJECT_0) _dispatch_main_queue_callback_4CF(NULL);
        // Bound the batch so heavy native input cannot starve Foundation timers.
        MSG message;
        for (unsigned i = 0; i < 32 && PeekMessageW(&message, NULL, 0, 0, PM_REMOVE); ++i) {
            if (message.message == WM_QUIT) return (int)message.wParam;
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}
