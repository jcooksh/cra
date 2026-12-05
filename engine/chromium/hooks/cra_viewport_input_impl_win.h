#ifndef CONTENT_BROWSER_RENDERER_HOST_CRA_VIEWPORT_INPUT_IMPL_WIN_H_
#define CONTENT_BROWSER_RENDERER_HOST_CRA_VIEWPORT_INPUT_IMPL_WIN_H_

#include "content/public/browser/cra_viewport_input_win.h"

#include <commctrl.h>
#include <windowsx.h>

#include <cmath>
#include <climits>

namespace content {
namespace {

constexpr UINT_PTR kCraViewport = 1;
constexpr UINT_PTR kCraLegacyChild = 2;
constexpr wchar_t kCraFirstMouseRelease[] = L"Cra.Viewport.FirstMouseRelease";

int CraPointerType(UINT message, WPARAM wp) {
  switch (message) {
    case WM_LBUTTONDOWN: return 1;
    case WM_LBUTTONDBLCLK: return 3;  // Distinguish the second press in transit.
    case WM_LBUTTONUP: return 2;
    case WM_MOUSEMOVE: return (wp & MK_LBUTTON) ? 6 : 5;
    default: return 0;
  }
}

LRESULT ForwardCraPointer(HWND child,
                          HWND viewport,
                          UINT message,
                          WPARAM wp,
                          LPARAM lp,
                          bool focus_on_press) {
  if (focus_on_press) {
    const HWND parent = ::GetParent(viewport);
    const HWND root = ::GetAncestor(viewport, GA_ROOT);
    const HWND focused = ::GetFocus();
    // Chromium's legacy input HWND deliberately preserves its parent's
    // keyboard focus. In Cra that parent Widget is embedded under an AppKit
    // window. Transfer focus to the clicked Widget while its root is active.
    if (parent && root && root == ::GetForegroundWindow() &&
        ::IsWindowVisible(viewport) && ::IsWindowEnabled(viewport) &&
        ::IsWindowEnabled(root) && focused != viewport &&
        (!focused || !::IsChild(viewport, focused))) {
      ::SetFocus(viewport);
      // A synchronous focus notification can close or move this pane.
      if (!::IsWindow(child) || ::GetParent(viewport) != parent ||
          (child != viewport && ::GetParent(child) != viewport)) {
        return 0;
      }
    }
  }
  return ::DefSubclassProc(child, message, wp, lp);
}

LRESULT DispatchCraPointer(HWND child, HWND viewport, const CraViewportInput& input,
                           UINT message, WPARAM wp, LPARAM lp) {
  const int original_type = CraPointerType(message, wp);
  const bool native_press = message == WM_LBUTTONDOWN ||
                            message == WM_LBUTTONDBLCLK ||
                            message == WM_RBUTTONDOWN ||
                            message == WM_RBUTTONDBLCLK;
  if (!input.pointer || !original_type) {
    return ForwardCraPointer(child, viewport, message, wp, lp, native_press);
  }
  HWND parent = ::GetParent(viewport);
  RECT client;
  POINT point = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
  const double scale = ::GetDpiForWindow(parent) / 96.0;
  if (!parent || scale <= 0 || !::GetClientRect(parent, &client) ||
      !::ClientToScreen(child, &point) || !::ScreenToClient(parent, &point)) {
    return ForwardCraPointer(child, viewport, message, wp, lp, native_press);
  }
  int type = original_type;
  double x = point.x / scale, y = (client.bottom - point.y) / scale;
  const double original_x = x, original_y = y;
  // Keep every flag unrelated to mouse monitors intact in the native message.
  unsigned modifiers = (wp & (MK_SHIFT | MK_CONTROL));
  if (::GetKeyState(VK_MENU) < 0) {
    modifiers |= 0x10000;
  }
  const DWORD stamp = ::GetMessageTime();
  const ULONGLONG now = ::GetTickCount64();
  const DWORD age = static_cast<DWORD>(now) - stamp;
  const double event_age = age <= now ? age / 1000.0 : 0;
  if (!input.pointer(parent, &type, &x, &y, &modifiers, event_age,
                     static_cast<int>(stamp))) {
    return 0;
  }
  // A Swift monitor can close or reparent the pane synchronously.
  if (!::IsWindow(child) || ::GetParent(viewport) != parent ||
      (child != viewport && ::GetParent(child) != viewport)) {
    return 0;
  }
  switch (type) {
    case 1: message = WM_LBUTTONDOWN; break;
    case 2: message = WM_LBUTTONUP; break;
    case 3: message = WM_LBUTTONDBLCLK; break;
    case 5:
    case 6: message = WM_MOUSEMOVE; break;
    default: return 0;
  }
  if (type != original_type) {
    if (type == 1 || type == 3 || type == 6) wp |= MK_LBUTTON;
    else wp &= ~static_cast<WPARAM>(MK_LBUTTON);
  }
  wp = (wp & ~static_cast<WPARAM>(MK_SHIFT | MK_CONTROL)) |
       (modifiers & (MK_SHIFT | MK_CONTROL));
  if (x != original_x || y != original_y) {
    const double px = std::round(x * scale);
    const double py = client.bottom - std::round(y * scale);
    if (!(px >= LONG_MIN && px <= LONG_MAX && py >= LONG_MIN && py <= LONG_MAX)) {
      return 0;
    }
    point = {static_cast<LONG>(px), static_cast<LONG>(py)};
    if (!::ClientToScreen(parent, &point) || !::ScreenToClient(child, &point) ||
        point.x < SHRT_MIN || point.x > SHRT_MAX ||
        point.y < SHRT_MIN || point.y > SHRT_MAX) {
      return 0;
    }
    lp = MAKELPARAM(point.x, point.y);
  }
  return ForwardCraPointer(child, viewport, message, wp, lp,
                           native_press && (type == 1 || type == 3));
}

// Chromium's intermediate renderer HWND handles activation itself. It also
// forwards mouse input to Views in C++ without revisiting the widget WndProc.
// Install on both HWNDs, using the same content-library subclass procedure.
LRESULT CALLBACK CraViewportInputProc(HWND child, UINT message, WPARAM wp,
                                      LPARAM lp, UINT_PTR id, DWORD_PTR data) {
  if (message == WM_NCDESTROY) {
    ::RemovePropW(child, kCraFirstMouseRelease);
    ::RemoveWindowSubclass(child, CraViewportInputProc, id);
    return ::DefSubclassProc(child, message, wp, lp);
  }
  HWND viewport = id == kCraViewport ? child : reinterpret_cast<HWND>(data);
  if (id == kCraLegacyChild &&
      (::GetParent(child) != reinterpret_cast<HWND>(data) ||
       !::GetWindowSubclass(::GetParent(child), CraViewportInputProc,
                            kCraViewport, &data))) {
    return ::DefSubclassProc(child, message, wp, lp);
  }
  const auto* input = reinterpret_cast<const CraViewportInput*>(data);
  if (message == WM_LBUTTONUP) {
    if (::RemovePropW(child, kCraFirstMouseRelease)) {
      return 0;
    }
  } else if (message == WM_LBUTTONDOWN || message == WM_LBUTTONDBLCLK) {
    ::RemovePropW(child, kCraFirstMouseRelease);
  } else if (message == WM_MOUSEACTIVATE && LOWORD(lp) == HTCLIENT &&
             HIWORD(lp) == WM_LBUTTONDOWN && input->first_mouse &&
             !input->first_mouse()) {
    const LRESULT answer = ::DefSubclassProc(child, message, wp, lp);
    if (answer == MA_ACTIVATE && ::IsWindow(child)) {
      ::SetPropW(child, kCraFirstMouseRelease, reinterpret_cast<HANDLE>(1));
      return MA_ACTIVATEANDEAT;
    }
    return answer;
  }
  return DispatchCraPointer(child, viewport, *input, message, wp, lp);
}

void UpdateCraLegacyInput(HWND child, HWND parent) {
  ::RemovePropW(child, kCraFirstMouseRelease);
  ::RemoveWindowSubclass(child, CraViewportInputProc, kCraLegacyChild);
  DWORD_PTR data = 0;
  if (parent && ::GetWindowSubclass(parent, CraViewportInputProc, kCraViewport, &data)) {
    ::SetWindowSubclass(child, CraViewportInputProc, kCraLegacyChild,
                        reinterpret_cast<DWORD_PTR>(parent));
  }
}

}  // namespace

bool InstallCraViewportInput(HWND viewport, const CraViewportInput* input) {
  return ::SetWindowSubclass(viewport, CraViewportInputProc, kCraViewport,
                             reinterpret_cast<DWORD_PTR>(input)) != FALSE;
}

}  // namespace content

#endif  // CONTENT_BROWSER_RENDERER_HOST_CRA_VIEWPORT_INPUT_IMPL_WIN_H_
