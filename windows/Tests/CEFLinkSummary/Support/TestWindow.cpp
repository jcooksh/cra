#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "LoopbackFixture.h"

#include <atomic>
#include <memory>
#include <thread>

namespace {
constexpr wchar_t windowClass[] = L"CraCefLinkSummaryTests";
constexpr UINT showResult = WM_APP + 1;
}

struct CraCefTestWindow {
    HANDLE ready = nullptr;
    std::atomic<HWND> handle = nullptr;
    std::thread worker;
    const wchar_t *label = L"Testing Cra's original link preview fetch with sandboxed CEF Chromium 156";

    ~CraCefTestWindow() {
        if (const auto window = handle.load()) PostMessageW(window, WM_CLOSE, 0, 0);
        if (worker.joinable()) worker.join();
        if (ready) CloseHandle(ready);
    }

    static LRESULT CALLBACK dispatch(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
        auto *self = reinterpret_cast<CraCefTestWindow *>(GetWindowLongPtrW(window, GWLP_USERDATA));
        if (message == WM_NCCREATE) {
            const auto *create = reinterpret_cast<const CREATESTRUCTW *>(lparam);
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
            return TRUE;
        }
        if (!self) return DefWindowProcW(window, message, wparam, lparam);
        switch (message) {
        case WM_PAINT: {
            PAINTSTRUCT paint{};
            const auto dc = BeginPaint(window, &paint);
            RECT client{};
            GetClientRect(window, &client);
            SetBkMode(dc, TRANSPARENT);
            SetTextColor(dc, GetSysColor(COLOR_WINDOWTEXT));
            const int size = MulDiv(26, static_cast<int>(GetDpiForWindow(window)), 96);
            const auto font = CreateFontW(-size, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                          OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                          DEFAULT_PITCH, L"Segoe UI");
            const auto previous = font ? SelectObject(dc, font) : nullptr;
            DrawTextW(dc, self->label, -1, &client, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
            if (font) {
                SelectObject(dc, previous);
                DeleteObject(font);
            }
            EndPaint(window, &paint);
            return 0;
        }
        case showResult:
            self->label = wparam ? L"Passed: real CEF fetch and original link preview policy"
                                 : L"Failed: see the Cra CEF test receipt";
            InvalidateRect(window, nullptr, TRUE);
            return 0;
        case WM_DESTROY:
            self->handle = nullptr;
            PostQuitMessage(0);
            return 0;
        default:
            return DefWindowProcW(window, message, wparam, lparam);
        }
    }

    void run() {
        const auto instance = GetModuleHandleW(nullptr);
        WNDCLASSEXW properties{sizeof(WNDCLASSEXW)};
        properties.lpfnWndProc = dispatch;
        properties.hInstance = instance;
        properties.hCursor = LoadCursorW(nullptr, MAKEINTRESOURCEW(32512));
        properties.hbrBackground = GetSysColorBrush(COLOR_WINDOW);
        properties.lpszClassName = windowClass;
        if (!RegisterClassExW(&properties)) {
            SetEvent(ready);
            return;
        }
        const auto primary = MonitorFromPoint(POINT{}, MONITOR_DEFAULTTOPRIMARY);
        MONITORINFO monitor{sizeof(MONITORINFO)};
        if (!GetMonitorInfoW(primary, &monitor)) {
            SetEvent(ready);
            return;
        }
        const auto window = CreateWindowExW(0, windowClass, L"Cra original link preview CEF verification",
                                            WS_OVERLAPPEDWINDOW, monitor.rcWork.left, monitor.rcWork.top, 800, 500,
                                            nullptr, nullptr, instance, this);
        handle = window;
        SetEvent(ready);
        if (!window) return;
        ShowWindow(window, SW_SHOWMAXIMIZED);
        UpdateWindow(window);
        SetForegroundWindow(window);
        MSG message{};
        while (GetMessageW(&message, nullptr, 0, 0) > 0) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
};

CraCefTestWindow *craCefTestWindowStart() {
    auto window = std::make_unique<CraCefTestWindow>();
    window->ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!window->ready) return nullptr;
    window->worker = std::thread([ptr = window.get()] { ptr->run(); });
    WaitForSingleObject(window->ready, INFINITE);
    return window->handle.load() ? window.release() : nullptr;
}

void craCefTestWindowStop(CraCefTestWindow *window) { delete window; }

int32_t craCefTestWindowIsForeground(CraCefTestWindow *window) {
    const auto handle = window ? window->handle.load() : nullptr;
    if (!handle || !IsWindowVisible(handle) || !IsZoomed(handle) || GetForegroundWindow() != handle) return 0;
    MONITORINFO monitor{sizeof(MONITORINFO)};
    return GetMonitorInfoW(MonitorFromWindow(handle, MONITOR_DEFAULTTONULL), &monitor)
        && (monitor.dwFlags & MONITORINFOF_PRIMARY) != 0;
}

void craCefTestWindowShowResult(CraCefTestWindow *window, int32_t passed) {
    if (window) {
        if (const auto handle = window->handle.load()) PostMessageW(handle, showResult, passed != 0, 0);
    }
}
