#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <commctrl.h>
#include <stdlib.h>
#include <wchar.h>
#include "MenuInteractionSupport.h"

static const UINT_PTR probeID = 2101;
static HMENU popup, submenu;
static TestMenuReceipt receipt;
static int rowToClick, submenuRowToClick;
static BOOL requestedSubmenu;
static POINT expectedOrigin, originalCursor;
static ULONGLONG deadline;

static LRESULT CALLBACK observe(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                               UINT_PTR id, DWORD_PTR context) {
    if (message == WM_INITMENUPOPUP && !popup) {
        popup = (HMENU)wparam;
        receipt.count = GetMenuItemCount(popup);
        submenu = GetSubMenu(popup, 0);
        if (submenu) receipt.submenuCount = GetMenuItemCount(submenu);
        for (int index = 0; index < receipt.count && index < 32; ++index) {
            wchar_t title[96] = {0};
            MENUITEMINFOW item = { .cbSize = sizeof(item), .fMask = MIIM_FTYPE | MIIM_STATE | MIIM_STRING,
                                   .dwTypeData = title, .cch = ARRAYSIZE(title) };
            if (!GetMenuItemInfoW(popup, index, TRUE, &item)) continue;
            if (item.fType & MFT_SEPARATOR) receipt.separators |= 1u << index;
            if (item.fState & MFS_DISABLED) receipt.disabledRows |= 1u << index;
            if (item.fState & MFS_CHECKED) receipt.checkedRows |= 1u << index;
            if (wcscmp(title, L"New Boost\x2026") == 0) receipt.unicodeTitle = 1;
        }
    }
    if (message == WM_INITMENUPOPUP && (HMENU)wparam == submenu) {
        wchar_t simplified[64] = {0}, traditional[64] = {0};
        receipt.submenuOpened = 1;
        GetMenuStringW(submenu, 0, simplified, ARRAYSIZE(simplified), MF_BYPOSITION);
        GetMenuStringW(submenu, 1, traditional, ARRAYSIZE(traditional), MF_BYPOSITION);
        receipt.chineseLabels = wcscmp(simplified, L"Chinese (Simplified)") == 0 &&
                                wcscmp(traditional, L"Chinese (Traditional)") == 0;
    }
    if (message == WM_NCDESTROY) RemoveWindowSubclass(window, observe, id);
    return DefSubclassProc(window, message, wparam, lparam);
}

static VOID CALLBACK interact(HWND window, UINT message, UINT_PTR id, DWORD time) {
    RECT first, destination;
    if (GetTickCount64() >= deadline || GetForegroundWindow() != window) {
        KillTimer(window, id);
        EndMenu();
        return;
    }
    if (!popup || !GetMenuItemRect(NULL, popup, 0, &first) || IsRectEmpty(&first)) return;
    receipt.visible = 1;
    // The popup border adds a few pixels to the top-left of the first item.
    receipt.anchorMatches = abs(first.left - expectedOrigin.x) < 16 && abs(first.top - expectedOrigin.y) < 16;
    if (receipt.sentInput) return;
    if (submenuRowToClick >= 0 && !receipt.submenuOpened) {
        if (requestedSubmenu) return;
        // Open the branch with the same pointer path as the popup it belongs to.
        requestedSubmenu = SetCursorPos((first.left + first.right) / 2,
                                        (first.top + first.bottom) / 2);
        return;
    }
    INPUT inputs[2] = {0};
    if (rowToClick < 0) {
        inputs[0].type = inputs[1].type = INPUT_KEYBOARD;
        inputs[0].ki.wVk = inputs[1].ki.wVk = VK_ESCAPE;
        inputs[1].ki.dwFlags = KEYEVENTF_KEYUP;
    } else {
        HMENU selectedMenu = submenuRowToClick >= 0 ? submenu : popup;
        int selectedRow = submenuRowToClick >= 0 ? submenuRowToClick : rowToClick;
        if (!GetMenuItemRect(NULL, selectedMenu, selectedRow, &destination) || IsRectEmpty(&destination)) return;
        if (!SetCursorPos((destination.left + destination.right) / 2,
                          (destination.top + destination.bottom) / 2)) return;
        inputs[0].type = inputs[1].type = INPUT_MOUSE;
        inputs[0].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
        inputs[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
    }
    receipt.sentInput = SendInput(ARRAYSIZE(inputs), inputs, sizeof(INPUT)) == ARRAYSIZE(inputs);
}

int testMenuBegin(void *owner, int row, int childRow, int x, int y) {
    HWND window = owner;
    POINT anchor = { x, y };
    if (GetForegroundWindow() != window || !ClientToScreen(window, &anchor) || !GetCursorPos(&originalCursor)) return 0;
    if (!SetWindowSubclass(window, observe, probeID, 0)) return 0;
    expectedOrigin = anchor;
    receipt = (TestMenuReceipt){0};
    popup = submenu = NULL;
    rowToClick = row;
    submenuRowToClick = childRow;
    requestedSubmenu = FALSE;
    deadline = GetTickCount64() + 3000;
    if (SetTimer(window, probeID, 125, interact)) return 1;
    RemoveWindowSubclass(window, observe, probeID);
    return 0;
}

TestMenuReceipt testMenuEnd(void *owner) {
    HWND window = owner;
    KillTimer(window, probeID);
    RemoveWindowSubclass(window, observe, probeID);
    if (rowToClick >= 0 && (receipt.sentInput || requestedSubmenu) && GetForegroundWindow() == window) {
        SetCursorPos(originalCursor.x, originalCursor.y);
    }
    receipt.destroyed = popup && !IsMenu(popup);
    receipt.submenuDestroyed = submenu && !IsMenu(submenu);
    popup = submenu = NULL;
    return receipt;
}
