#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "CarbonProbe.h"

static HWND probe;
static wchar_t prompt[256] = L"Opening the Windows native keyboard probe...";

static LRESULT CALLBACK probeProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    if (message == WM_DESTROY) {
        probe = NULL;
        return 0;
    }
    if (message == WM_PAINT) {
        PAINTSTRUCT paint;
        HDC dc = BeginPaint(hwnd, &paint);
        RECT area;
        GetClientRect(hwnd, &area);
        FillRect(dc, &area, (HBRUSH)(COLOR_WINDOW + 1));
        HFONT font = CreateFontW(-28, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
        HGDIOBJ old = font ? SelectObject(dc, font) : NULL;
        area.left += 42;
        area.top += 48;
        DrawTextW(dc, prompt, -1, &area, DT_LEFT | DT_TOP | DT_WORDBREAK | DT_NOPREFIX);
        if (old) SelectObject(dc, old);
        if (font) DeleteObject(font);
        EndPaint(hwnd, &paint);
        return 0;
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

int craCarbonProbeOpen(void) {
    WNDCLASSW c = {0};
    c.hInstance = GetModuleHandleW(NULL);
    c.lpfnWndProc = probeProc;
    c.lpszClassName = L"Cra.CarbonKeyboard.Probe";
    if (!RegisterClassW(&c)) return 0;
    probe = CreateWindowExW(0, c.lpszClassName, L"Cra original keyboard and global hotkey checks",
                           WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 740, 420,
                           NULL, NULL, c.hInstance, NULL);
    if (!probe) return 0;
    ShowWindow(probe, SW_SHOWMAXIMIZED);
    SetForegroundWindow(probe);
    return 1;
}

void craCarbonProbeTitle(const uint16_t *title) {
    if (!probe || !title) return;
    lstrcpynW(prompt, (const wchar_t *)title, (int)(sizeof(prompt) / sizeof(prompt[0])));
    InvalidateRect(probe, NULL, TRUE);
    UpdateWindow(probe);
}

int craCarbonProbeReady(void) {
    MONITORINFO monitor = { sizeof(monitor) };
    return probe && GetForegroundWindow() == probe && IsZoomed(probe) &&
           GetMonitorInfoW(MonitorFromWindow(probe, MONITOR_DEFAULTTONULL), &monitor) &&
           (monitor.dwFlags & MONITORINFOF_PRIMARY);
}

int craCarbonProbePump(unsigned milliseconds) {
    if (!probe) return 0;
    MsgWaitForMultipleObjectsEx(0, NULL, milliseconds, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) return 0;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return probe != NULL;
}

int craCarbonProbeSendKeys(void) {
    if (!craCarbonProbeReady()) return 0;
    const WORD keys[] = {VK_CONTROL, VK_MENU, VK_F9, VK_F9, VK_MENU, VK_CONTROL};
    INPUT input[6] = {0};
    for (unsigned i = 0; i < 6; ++i) {
        input[i].type = INPUT_KEYBOARD;
        input[i].ki.wVk = keys[i];
        if (i >= 3) input[i].ki.dwFlags = KEYEVENTF_KEYUP;
    }
    return SendInput(6, input, sizeof(INPUT)) == 6;
}

void craCarbonProbeClose(void) { if (probe) DestroyWindow(probe); }
