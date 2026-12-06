#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>

#include "WinHost.h"

#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "advapi32.lib")

enum { statusMessage = WM_APP + 1, statusRetryTimer = 1, statusIconID = 1 };
static const wchar_t statusClass[] = L"CraStatusItemMessageWindow";
static UINT taskbarCreated;

typedef struct CraStatusState {
    NOTIFYICONDATAW data;
    CraStatusItemEvent event;
    void *context;
    BOOL registered;
} CraStatusState;

static void addIcon(CraStatusState *state) {
    if (!state->data.hIcon) return;
    state->registered = Shell_NotifyIconW(NIM_ADD, &state->data) ||
                        Shell_NotifyIconW(NIM_MODIFY, &state->data);
    if (state->registered) {
        state->data.uVersion = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, &state->data);
        KillTimer(state->data.hWnd, statusRetryTimer);
    } else {
        SetTimer(state->data.hWnd, statusRetryTimer, 1000, NULL);
    }
}

static void removeIcon(CraStatusState *state) {
    KillTimer(state->data.hWnd, statusRetryTimer);
    if (state->registered) Shell_NotifyIconW(NIM_DELETE, &state->data);
    state->registered = FALSE;
}

static LRESULT CALLBACK statusWindowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam) {
    CraStatusState *state = (CraStatusState *)GetWindowLongPtrW(window, GWLP_USERDATA);
    if (!state) return DefWindowProcW(window, message, wParam, lParam);
    if ((taskbarCreated && message == taskbarCreated) || (message == WM_TIMER && wParam == statusRetryTimer)) {
        addIcon(state);
        return 0;
    }
    switch (message) {
    case statusMessage: {
        const WORD action = LOWORD(lParam);
        if (HIWORD(lParam) != statusIconID || !state->registered ||
            (action != NIN_SELECT && action != NIN_KEYSELECT && action != WM_CONTEXTMENU)) return 0;
        NOTIFYICONIDENTIFIER identifier = {0};
        identifier.cbSize = sizeof(identifier);
        identifier.hWnd = window;
        identifier.uID = statusIconID;
        RECT rect;
        POINT point;
        if (SUCCEEDED(Shell_NotifyIconGetRect(&identifier, &rect))) {
            point.x = rect.left;
            point.y = rect.top;
        } else if (!GetCursorPos(&point)) {
            return 0;
        }
        // Move the hidden popup owner onto the icon's monitor for per-monitor DPI.
        SetWindowPos(window, NULL, point.x, point.y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        state->event(state->context, window, 0, point.x, point.y);
        return 0;
    }
    case WM_SETTINGCHANGE:
    case WM_SYSCOLORCHANGE:
        state->event(state->context, window, 1, 0, 0);
        return 0;
    case WM_DESTROY:
        removeIcon(state);
        return 0;
    case WM_NCDESTROY:
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        craDestroyWindowIcon(state->data.hIcon);
        HeapFree(GetProcessHeap(), 0, state);
        break;
    }
    return DefWindowProcW(window, message, wParam, lParam);
}

void *craStatusItemCreate(void *context, CraStatusItemEvent event) {
    if (!event) return NULL;
    HINSTANCE instance = GetModuleHandleW(NULL);
    WNDCLASSW klass = {0};
    klass.lpfnWndProc = statusWindowProc;
    klass.hInstance = instance;
    klass.lpszClassName = statusClass;
    if (!RegisterClassW(&klass) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return NULL;
    if (!taskbarCreated) taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    // A hidden top-level tool window receives the shell's TaskbarCreated broadcast.
    HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, statusClass, L"", WS_POPUP, 0, 0, 0, 0,
                                  NULL, NULL, instance, NULL);
    if (!window) return NULL;
    CraStatusState *state = HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(*state));
    if (!state) {
        DestroyWindow(window);
        return NULL;
    }
    state->context = context;
    state->event = event;
    state->data.cbSize = sizeof(state->data);
    state->data.hWnd = window;
    state->data.uID = statusIconID;
    state->data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    state->data.uCallbackMessage = statusMessage;
    SetWindowLongPtrW(window, GWLP_USERDATA, (LONG_PTR)state);
    return window;
}

void craStatusItemSetIcon(void *handle, void *icon, const uint16_t *label, size_t length) {
    CraStatusState *state = (CraStatusState *)GetWindowLongPtrW((HWND)handle, GWLP_USERDATA);
    if (!state) {
        craDestroyWindowIcon(icon);
        return;
    }
    HICON previous = state->data.hIcon;
    state->data.hIcon = (HICON)icon;
    const size_t capacity = ARRAYSIZE(state->data.szTip) - 1;
    const size_t count = length < capacity ? length : capacity;
    for (size_t i = 0; i < count; ++i) state->data.szTip[i] = label[i];
    state->data.szTip[count] = 0;
    if (!icon) {
        removeIcon(state);
    } else if (!state->registered || !Shell_NotifyIconW(NIM_MODIFY, &state->data)) {
        addIcon(state);
    }
    craDestroyWindowIcon(previous);
}

void craStatusItemDestroy(void *handle) { DestroyWindow((HWND)handle); }

void craStatusItemRestoreFocus(void *handle) {
    CraStatusState *state = (CraStatusState *)GetWindowLongPtrW((HWND)handle, GWLP_USERDATA);
    if (state && state->registered) Shell_NotifyIconW(NIM_SETFOCUS, &state->data);
}

uint32_t craStatusItemForeground(void) {
    HIGHCONTRASTW contrast = {0};
    contrast.cbSize = sizeof(contrast);
    if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast), &contrast, 0) &&
        (contrast.dwFlags & HCF_HIGHCONTRASTON)) return GetSysColor(COLOR_BTNTEXT);

    DWORD light = 0;
    DWORD size = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"SystemUsesLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size);
    return light ? RGB(0, 0, 0) : RGB(255, 255, 255);
}
