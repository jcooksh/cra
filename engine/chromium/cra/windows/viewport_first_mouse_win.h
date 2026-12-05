#ifndef CRA_WINDOWS_VIEWPORT_FIRST_MOUSE_WIN_H_
#define CRA_WINDOWS_VIEWPORT_FIRST_MOUSE_WIN_H_

#include <windows.h>
#include <commctrl.h>

#include "cra/windows/page_viewport_win.h"

namespace cra {

// Track the matching release on the viewport that consumed the press. A new
// press cancels a pending release if the pointer was released elsewhere.
inline constexpr wchar_t kFirstMouseRelease[] = L"Cra.Viewport.FirstMouseRelease";

inline LRESULT CALLBACK ViewportFirstMouseProc(HWND child, UINT message,
                                               WPARAM wp, LPARAM lp,
                                               UINT_PTR id, DWORD_PTR data) {
  if (message == WM_NCDESTROY) {
    ::RemovePropW(child, kFirstMouseRelease);
    ::RemoveWindowSubclass(child, ViewportFirstMouseProc, id);
  } else if (message == WM_LBUTTONUP) {
    if (::RemovePropW(child, kFirstMouseRelease)) {
      return 0;
    }
  } else if (message == WM_LBUTTONDOWN || message == WM_LBUTTONDBLCLK) {
    ::RemovePropW(child, kFirstMouseRelease);
  } else if (message == WM_MOUSEACTIVATE && LOWORD(lp) == HTCLIENT &&
             HIWORD(lp) == WM_LBUTTONDOWN) {
    const auto callback = *reinterpret_cast<CraHostedFirstMouseFn*>(data);
    if (callback && !callback()) {
      const LRESULT answer = ::DefSubclassProc(child, message, wp, lp);
      // Preserve Chromium's own touch, menu and no-activation decisions.
      if (answer == MA_ACTIVATE && ::IsWindow(child)) {
        ::SetPropW(child, kFirstMouseRelease, reinterpret_cast<HANDLE>(1));
        return MA_ACTIVATEANDEAT;
      }
      return answer;
    }
  }
  return ::DefSubclassProc(child, message, wp, lp);
}

// Chromium can answer WM_MOUSEACTIVATE without forwarding it to the Swift
// window. Install on its owned Views child. The registration lives on the UI
// thread and the callback slot outlives every attached viewport.
inline bool InstallViewportFirstMouse(HWND child, CraHostedFirstMouseFn* slot) {
  return ::SetWindowSubclass(child, ViewportFirstMouseProc, 0,
                             reinterpret_cast<DWORD_PTR>(slot)) != FALSE;
}

}  // namespace cra

#endif  // CRA_WINDOWS_VIEWPORT_FIRST_MOUSE_WIN_H_
