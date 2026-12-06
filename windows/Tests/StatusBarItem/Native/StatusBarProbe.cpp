#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <commctrl.h>
#include <shellapi.h>
#include <oleacc.h>
#include <UIAutomation.h>
#include <wrl/client.h>

#include "StatusBarProbe.h"

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "comctl32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "uiautomationcore.lib")

namespace {
constexpr UINT_PTR observerID = 4631;
constexpr UINT_PTR timerID = 4632;
constexpr UINT iconID = 1;
HMENU popup;
POINT originalCursor;
ULONGLONG startedAt;
unsigned clickCount;
bool cancelMenu;
CraStatusBarReceipt receipt;

bool iconRect(HWND window, RECT *rect) {
    NOTIFYICONIDENTIFIER id{};
    id.cbSize = sizeof(id);
    id.hWnd = window;
    id.uID = iconID;
    return SUCCEEDED(Shell_NotifyIconGetRect(&id, rect)) && !IsRectEmpty(rect);
}

bool clickAt(const RECT &rect) {
    if (!SetCursorPos((rect.left + rect.right) / 2, (rect.top + rect.bottom) / 2)) return false;
    INPUT actions[2]{};
    actions[0].type = actions[1].type = INPUT_MOUSE;
    actions[0].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
    actions[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
    return SendInput(ARRAYSIZE(actions), actions, sizeof(INPUT)) == ARRAYSIZE(actions);
}

bool escape() {
    INPUT actions[2]{};
    actions[0].type = actions[1].type = INPUT_KEYBOARD;
    actions[0].ki.wVk = actions[1].ki.wVk = VK_ESCAPE;
    actions[1].ki.dwFlags = KEYEVENTF_KEYUP;
    return SendInput(ARRAYSIZE(actions), actions, sizeof(INPUT)) == ARRAYSIZE(actions);
}

bool openTrayOverflow() {
    using Microsoft::WRL::ComPtr;
    const HRESULT apartment = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE) return false;
    const bool opened = [] {
        HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
        if (!taskbar) return false;
        ComPtr<IUIAutomation> automation;
        if (FAILED(CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation)))) return false;
        ComPtr<IUIAutomationElement> root;
        if (FAILED(automation->ElementFromHandle(taskbar, &root)) || !root) return false;
        VARIANT name{};
        name.vt = VT_BSTR;
        name.bstrVal = SysAllocString(L"Show hidden icons");
        if (!name.bstrVal) return false;
        ComPtr<IUIAutomationCondition> condition;
        const HRESULT matched = automation->CreatePropertyCondition(UIA_NamePropertyId, name, &condition);
        VariantClear(&name);
        if (FAILED(matched)) return false;
        ComPtr<IUIAutomationElement> caret;
        if (FAILED(root->FindFirst(TreeScope_Descendants, condition.Get(), &caret)) || !caret) return false;
        RECT rect{};
        return SUCCEEDED(caret->get_CurrentBoundingRectangle(&rect)) && !IsRectEmpty(&rect) && clickAt(rect);
    }();
    if (SUCCEEDED(apartment)) CoUninitialize();
    return opened;
}

LRESULT CALLBACK observe(HWND window, UINT message, WPARAM wParam, LPARAM lParam, UINT_PTR id, DWORD_PTR) {
    if (message == WM_INITMENUPOPUP && !popup) {
        popup = (HMENU)wParam;
        receipt.menuItems = GetMenuItemCount(popup);
    }
    if (message == WM_NCDESTROY) RemoveWindowSubclass(window, observe, id);
    return DefSubclassProc(window, message, wParam, lParam);
}

VOID CALLBACK interact(HWND owner, UINT, UINT_PTR id, DWORD) {
    const auto elapsed = GetTickCount64() - startedAt;
    if (elapsed >= 4000) {
        KillTimer(owner, id);
        if (popup && IsMenu(popup)) EndMenu();
        return;
    }
    RECT rect{};
    if (popup) {
        if (receipt.sentInput || !GetMenuItemRect(nullptr, popup, 0, &rect) || IsRectEmpty(&rect)) return;
        receipt.popupVisible = GetForegroundWindow() == owner;
        receipt.sentInput = cancelMenu ? escape() : clickAt(rect);
        return;
    }
    if (clickCount == 0 || (clickCount == 1 && elapsed > 800) || (clickCount == 2 && elapsed > 1600)) {
        const bool available = iconRect(owner, &rect);
        if (available) {
            const POINT position{(rect.left + rect.right) / 2, (rect.top + rect.bottom) / 2};
            receipt.iconOnPrimary = MonitorFromPoint(position, MONITOR_DEFAULTTONEAREST) ==
                                    MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
        }
        if (clickCount == 1 || !available) {
            if (!openTrayOverflow() && available) clickAt(rect);
        } else if (available) {
            clickAt(rect);
        }
        ++clickCount;
    }
}
}

void *testStatusBarOwner(void) {
    HWND window = nullptr;
    while ((window = FindWindowExW(nullptr, window, L"CraStatusItemMessageWindow", nullptr))) {
        DWORD pid = 0;
        GetWindowThreadProcessId(window, &pid);
        if (pid == GetCurrentProcessId()) return window;
    }
    return nullptr;
}

int testStatusBarRegistered(void *handle) {
    RECT rect;
    return iconRect((HWND)handle, &rect);
}

int testStatusBarExplorerRestart(void *handle) {
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = (HWND)handle;
    data.uID = iconID;
    if (!Shell_NotifyIconW(NIM_DELETE, &data)) return 0;
    SendMessageW(data.hWnd, RegisterWindowMessageW(L"TaskbarCreated"), 0, 0);
    return 1;
}

int testStatusBarBegin(void *handle, int cancel) {
    HWND owner = (HWND)handle;
    popup = nullptr;
    clickCount = 0;
    cancelMenu = cancel != 0;
    receipt = {};
    startedAt = GetTickCount64();
    if (!GetCursorPos(&originalCursor) || !SetWindowSubclass(owner, observe, observerID, 0)) return 0;
    if (SetTimer(owner, timerID, 100, interact)) return 1;
    RemoveWindowSubclass(owner, observe, observerID);
    return 0;
}

int testStatusBarFinished(void) { return receipt.sentInput && popup && !IsMenu(popup); }

CraStatusBarReceipt testStatusBarEnd(void *handle) {
    HWND owner = (HWND)handle;
    KillTimer(owner, timerID);
    RemoveWindowSubclass(owner, observe, observerID);
    if (clickCount) SetCursorPos(originalCursor.x, originalCursor.y);
    return receipt;
}
