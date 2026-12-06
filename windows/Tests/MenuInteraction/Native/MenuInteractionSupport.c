#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <commctrl.h>
#include <oleacc.h>
#include <stdlib.h>
#include <wchar.h>
#include "MenuInteractionSupport.h"

#pragma comment(lib, "oleacc.lib")
#pragma comment(lib, "oleaut32.lib")

static const UINT_PTR probeID = 2101;
static HMENU popup, submenu;
static TestMenuReceipt receipt;
static int rowToClick, submenuRowToClick;
static HBITMAP images[32];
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
            MENUITEMINFOW item = { .cbSize = sizeof(item), .fMask = MIIM_FTYPE | MIIM_STATE | MIIM_STRING | MIIM_BITMAP,
                                   .dwTypeData = title, .cch = ARRAYSIZE(title) };
            if (!GetMenuItemInfoW(popup, index, TRUE, &item)) continue;
            if (item.hbmpItem && GetObjectType(item.hbmpItem) == OBJ_BITMAP) {
                images[index] = item.hbmpItem;
                receipt.images |= 1u << index;
                DIBSECTION dib = {0};
                if (GetObjectW(item.hbmpItem, sizeof(dib), &dib) == sizeof(dib) &&
                    dib.dsBm.bmBitsPixel == 32 && dib.dsBm.bmBits) {
                    const BYTE *bits = dib.dsBm.bmBits;
                    int colored = 0, gray = 0, transparent = 0, translucent = 0, colorBalance = 0;
                    for (int y = 0; y < dib.dsBm.bmHeight; ++y) {
                        for (int x = 0; x < dib.dsBm.bmWidth; ++x) {
                            const BYTE *p = bits + y * dib.dsBm.bmWidthBytes + x * 4;
                            if (!p[3]) ++transparent;
                            else if (p[0] == p[1] && p[1] == p[2]) ++gray;
                            else ++colored;
                            if (p[3] && p[3] < 255) ++translucent;
                            if (p[2] > p[1] + 32 && p[2] > p[0] + 32) ++colorBalance;
                            if (p[1] > p[2] + 32 && p[1] > p[0] + 32) --colorBalance;
                        }
                    }
                    if (index == 0) {
                        receipt.imageSize = dib.dsBm.bmWidth;
                        receipt.imageDpi = GetDpiForWindow(window);
                        receipt.transparentPixels = transparent;
                        receipt.translucentPixels = translucent;
                        receipt.colorPixels = colored;
                        receipt.bitmapColorBalance = colorBalance;
                    }
                    if ((item.fState & MFS_DISABLED) && gray && !colored) receipt.disabledGray = 1;
                }
            }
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
    if (receipt.bitmapColorBalance) {
        receipt.displayedRedPixels = receipt.displayedGreenPixels = 0;
        // Inspect the visible popup itself, before keyboard or pointer highlight can repaint it.
        HDC screen = GetDC(NULL);
        if (screen) {
            int right = min(first.right, first.left + receipt.imageSize * 4);
            for (int y = first.top; y < first.bottom; ++y) {
                for (int x = first.left; x < right; ++x) {
                    COLORREF pixel = GetPixel(screen, x, y);
                    int r = GetRValue(pixel), g = GetGValue(pixel), b = GetBValue(pixel);
                    if (r > g + 48 && r > b + 48) ++receipt.displayedRedPixels;
                    if (g > r + 48 && g > b + 48) ++receipt.displayedGreenPixels;
                }
            }
            ReleaseDC(NULL, screen);
        }
        // Menu geometry can become available one compositor frame before its bitmap pixels.
        int matchingPixels = receipt.bitmapColorBalance > 0 ? receipt.displayedRedPixels : receipt.displayedGreenPixels;
        if (!matchingPixels && GetTickCount64() < deadline - 2100) return;
    }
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
    ZeroMemory(images, sizeof(images));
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
    GdiFlush();
    for (int index = 0; index < ARRAYSIZE(images); ++index) {
        BITMAP bitmap = {0};
        // GetObjectType can still infer OBJ_BITMAP from a stale handle.
        if (images[index] && !GetObjectW(images[index], sizeof(bitmap), &bitmap))
            receipt.releasedImages |= 1u << index;
    }
    popup = submenu = NULL;
    return receipt;
}

int testAccessibleSelection(void *owner, int x, int y) {
    POINT point = {x, y};
    IAccessible *root = NULL;
    if (!ClientToScreen(owner, &point) || FAILED(AccessibleObjectFromWindow(owner, OBJID_CLIENT,
            &IID_IAccessible, (void **)&root)) || !root) return -1;

    int selected = -1;
    VARIANT hit = {0}, state = {0};
    if (IAccessible_accHitTest(root, point.x, point.y, &hit) == S_OK) {
        if (hit.vt == VT_DISPATCH && hit.pdispVal) {
            IAccessible *child = NULL;
            if (SUCCEEDED(IDispatch_QueryInterface(hit.pdispVal, &IID_IAccessible, (void **)&child)) && child) {
                VARIANT self = {.vt = VT_I4, .lVal = CHILDID_SELF};
                IAccessible_get_accState(child, self, &state);
                IAccessible_Release(child);
            }
        } else if (hit.vt == VT_I4) {
            IAccessible_get_accState(root, hit, &state);
        }
        if (state.vt == VT_I4) selected = (state.lVal & STATE_SYSTEM_SELECTED) != 0;
    }
    VariantClear(&state);
    VariantClear(&hit);
    IAccessible_Release(root);
    return selected;
}
