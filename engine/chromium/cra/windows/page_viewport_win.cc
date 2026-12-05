#include "cra/windows/page_viewport_win.h"

#include <windows.h>

#include <iterator>
#include <memory>
#include <string_view>
#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/supports_user_data.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "components/input/native_web_keyboard_event.h"
#include "cra/windows/hosted_tab_adoption_win.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/cra_viewport_input_win.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "ui/display/types/display_constants.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/view_tracker.h"
#include "ui/views/widget/desktop_aura/desktop_native_widget_aura.h"
#include "ui/views/widget/desktop_aura/desktop_window_tree_host_win.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/fullscreen_handler.h"
#include "ui/views/win/hwnd_util.h"

namespace {

const int kViewportKey = 0;
content::CraViewportInput viewport_input = {};
CraHostedZoomKeyFn hosted_zoom_key = nullptr;
// WinHost retains its menu during the native fullscreen frame transition.
constexpr wchar_t kFullscreenProperty[] = L"CraHostedContentFullscreen";

bool IsCurrentUiWindow(HWND window) {
  DWORD process_id = 0;
  if (!window) {
    return false;
  }
  const DWORD owner = ::GetWindowThreadProcessId(window, &process_id);
  return owner == ::GetCurrentThreadId() && process_id == ::GetCurrentProcessId();
}

bool IsAppParent(HWND window) {
  if (!IsCurrentUiWindow(window)) {
    return false;
  }
  const HWND root = ::GetAncestor(window, GA_ROOT);
  return IsCurrentUiWindow(root) &&
         !views::DesktopWindowTreeHostWin::GetContentWindowForHWND(window) &&
         !views::DesktopWindowTreeHostWin::GetContentWindowForHWND(root);
}

content::WebContents* LivePage(void* ptr) {
  if (!ptr || !content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return nullptr;
  }
  auto* page = static_cast<content::WebContents*>(ptr);
  return page->IsBeingDestroyed() ? nullptr : page;
}

bool ContainsFocus(HWND viewport) {
  const HWND focused = ::GetFocus();
  return focused && (focused == viewport || ::IsChild(viewport, focused));
}

bool ReleaseViewportFocus(HWND viewport) {
  const HWND parent = ::GetParent(viewport);
  if (!IsAppParent(parent)) {
    return false;
  }
  if (ContainsFocus(viewport)) {
    ::SetFocus(parent);
  }
  return !ContainsFocus(viewport);
}

HWND FullscreenRoot(HWND child) {
  if (!child) {
    return nullptr;
  }
  const HWND root = ::GetParent(child);
  wchar_t name[32];
  const int length =
      ::GetClassNameW(root, name, static_cast<int>(std::size(name)));
  if (!IsAppParent(root) || root != ::GetAncestor(child, GA_ROOT) ||
      length == 0 ||
      std::wstring_view(name, static_cast<size_t>(length)) !=
          L"CraFrameworkWindow") {
    return nullptr;
  }
  return root;
}

class FullscreenPlacement {
 public:
  FullscreenPlacement(HWND root, HWND child) : root_(root), child_(child) {
    handler_.set_hwnd(root);
  }

  bool Enter(int64_t display_id);
  void Exit();
  bool IsCurrent() const {
    return IsCurrentUiWindow(root_) &&
           ::GetPropW(root_, kFullscreenProperty) == child_;
  }
  bool Resize() const;

 private:
  void HideNotice();

  const HWND root_;
  const HWND child_;
  views::FullscreenHandler handler_;
  HWND notice_ = nullptr;
  base::OneShotTimer notice_timer_;
};

bool FullscreenPlacement::Enter(int64_t display_id) {
  if (::GetPropW(root_, kFullscreenProperty) ||
      !::SetPropW(root_, kFullscreenProperty, child_)) {
    return false;
  }

  // Keep the exit instruction in an app-owned HWND above the renderer.
  notice_ = ::CreateWindowExW(
      0, L"STATIC", L"Cra fullscreen  -  Press Esc to exit",
      WS_CHILD | WS_DISABLED | WS_BORDER | SS_CENTER | SS_CENTERIMAGE,
      0, 0, 0, 0, root_, nullptr, ::GetModuleHandleW(nullptr), nullptr);
  if (!notice_) {
    Exit();
    return false;
  }
  ::SendMessageW(notice_, WM_SETFONT,
                 reinterpret_cast<WPARAM>(::GetStockObject(DEFAULT_GUI_FONT)),
                 FALSE);
  handler_.SetFullscreen(true, display_id);
  MONITORINFO monitor = {};
  monitor.cbSize = sizeof(monitor);
  RECT frame = {};
  if (!IsCurrent() || !::GetWindowRect(root_, &frame) ||
      !::GetMonitorInfoW(::MonitorFromWindow(root_, MONITOR_DEFAULTTONEAREST),
                         &monitor) ||
      !::EqualRect(&frame, &monitor.rcMonitor) || !Resize()) {
    Exit();
    return false;
  }
  ::ShowWindow(notice_, SW_SHOWNOACTIVATE);
  if (IsCurrent()) {
    notice_timer_.Start(
        FROM_HERE, base::Seconds(4),
        base::BindOnce(&FullscreenPlacement::HideNotice,
                       base::Unretained(this)));
  }
  return true;
}

void FullscreenPlacement::Exit() {
  notice_timer_.Stop();
  if (!IsCurrent()) {
    return;
  }
  ::RemovePropW(root_, kFullscreenProperty);
  if (const HWND notice = std::exchange(notice_, nullptr);
      notice && ::GetParent(notice) == root_) {
    ::DestroyWindow(notice);
  }
  if (handler_.fullscreen()) {
    const bool was_visible = (::GetWindowLongPtrW(root_, GWL_STYLE) & WS_VISIBLE);
    handler_.SetFullscreen(false, display::kInvalidDisplayId);
    if (!was_visible && IsCurrentUiWindow(root_) &&
        !::GetPropW(root_, kFullscreenProperty)) {
      ::ShowWindow(root_, SW_HIDE);
    }
  }
}

void FullscreenPlacement::HideNotice() {
  if (IsCurrent() && notice_ && ::GetParent(notice_) == root_) {
    ::ShowWindow(notice_, SW_HIDE);
  }
}

bool FullscreenPlacement::Resize() const {
  RECT rect = {};
  if (!IsCurrent() || ::GetParent(child_) != root_ ||
      !::GetClientRect(root_, &rect) || rect.right <= 0 || rect.bottom <= 0 ||
      !::SetWindowPos(child_, HWND_TOP, 0, 0, rect.right, rect.bottom,
                      SWP_NOACTIVATE)) {
    return false;
  }
  if (!IsCurrent() || !notice_ || ::GetParent(notice_) != root_) {
    return false;
  }
  const int dpi = ::GetDpiForWindow(root_);
  const int width = ::MulDiv(275, dpi, USER_DEFAULT_SCREEN_DPI);
  const int height = ::MulDiv(32, dpi, USER_DEFAULT_SCREEN_DPI);
  return ::SetWindowPos(notice_, HWND_TOP, (rect.right - width) / 2, height,
                        width, height, SWP_NOACTIVATE);
}

class Viewport final : public base::SupportsUserData::Data {
 public:
  explicit Viewport(HWND parent);
  ~Viewport() override;

  static Viewport* Get(const content::WebContents& page);

  HWND Window() const;
  bool Resize(int32_t x, int32_t y, int32_t width, int32_t height);
  bool Show(bool visible);
  void Attach(content::WebContents& page);
  bool CanEnterFullscreen() const;
  bool EnterFullscreen(content::WebContents& page, int64_t display_id);
  void ExitFullscreen(content::WebContents& page);
  bool IsFullscreen() const;

 private:
  std::unique_ptr<views::Widget> widget_;
  views::ViewTracker view_;
  gfx::Rect normal_bounds_;
  std::shared_ptr<FullscreenPlacement> fullscreen_;
};

Viewport::Viewport(HWND parent) : widget_(std::make_unique<views::Widget>()) {
  views::Widget::InitParams params(
      views::Widget::InitParams::CLIENT_OWNS_WIDGET,
      views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
  auto* native = new views::DesktopNativeWidgetAura(widget_.get());
  auto* host = new views::DesktopWindowTreeHostWin(widget_.get(), native);
  host->SetCraClientParent(parent);
  params.native_widget = native;
  params.desktop_window_tree_host = host;
  params.bounds = gfx::Rect(0, 0, 1, 1);
  params.name = "CraPageViewport";
  widget_->Init(std::move(params));
  auto* web_view = widget_->SetContentsView(std::make_unique<views::WebView>());
  web_view->AllowCraHostedPageAttachment();
  view_.SetView(web_view);
}

Viewport::~Viewport() {
  if (fullscreen_) {
    fullscreen_->Exit();
  }
  if (view_.view()) {
    static_cast<views::WebView*>(view_.view())->SetWebContents(nullptr);
  }
}

Viewport* Viewport::Get(const content::WebContents& page) {
  return static_cast<Viewport*>(page.GetUserData(&kViewportKey));
}

HWND Viewport::Window() const {
  if (widget_->IsClosed()) {
    return nullptr;
  }
  const HWND child = views::HWNDForWidget(widget_.get());
  if (!IsCurrentUiWindow(child) || !IsAppParent(::GetParent(child))) {
    return nullptr;
  }
  return child;
}

bool Viewport::Resize(int32_t x, int32_t y, int32_t width, int32_t height) {
  const HWND child = Window();
  if (!child || width <= 0 || height <= 0) {
    return false;
  }
  if (auto fullscreen = fullscreen_; fullscreen && fullscreen->IsCurrent()) {
    return fullscreen->Resize();
  }
  normal_bounds_.SetRect(x, y, width, height);
  return ::SetWindowPos(child, nullptr, x, y, width, height,
                        SWP_NOACTIVATE | SWP_NOZORDER);
}

bool Viewport::Show(bool visible) {
  const HWND child = Window();
  if (!child) {
    return false;
  }
  if (visible) {
    widget_->ShowInactive();
  } else {
    widget_->Hide();
    ReleaseViewportFocus(child);
  }
  return true;
}

void Viewport::Attach(content::WebContents& page) {
  static_cast<views::WebView*>(view_.view())->SetWebContents(&page);
}

bool Viewport::CanEnterFullscreen() const {
  const HWND child = Window();
  const HWND root = FullscreenRoot(child);
  return root && root == ::GetForegroundWindow() && !::IsIconic(root) &&
         ::IsWindowEnabled(root) && ::IsWindowEnabled(child) &&
         ::IsWindowVisible(child) && ContainsFocus(child) &&
         (!::GetPropW(root, kFullscreenProperty) || IsFullscreen());
}

bool Viewport::EnterFullscreen(content::WebContents& page,
                               int64_t display_id) {
  if (IsFullscreen()) {
    return true;
  }
  if (!CanEnterFullscreen()) {
    return false;
  }
  const HWND child = Window();
  const HWND root = FullscreenRoot(child);
  auto placement = std::make_shared<FullscreenPlacement>(root, child);
  auto live_page = page.GetWeakPtr();
  fullscreen_ = placement;
  if (!placement->Enter(display_id)) {
    if (live_page && Viewport::Get(*live_page) == this &&
        fullscreen_ == placement) {
      fullscreen_.reset();
    }
    return false;
  }
  return live_page && Viewport::Get(*live_page) == this &&
         placement->IsCurrent();
}

void Viewport::ExitFullscreen(content::WebContents& page) {
  auto placement = std::exchange(fullscreen_, nullptr);
  if (!placement) {
    return;
  }
  auto live_page = page.GetWeakPtr();
  placement->Exit();
  if (live_page && Viewport::Get(*live_page) == this) {
    const gfx::Rect bounds = normal_bounds_;
    Resize(bounds.x(), bounds.y(), bounds.width(), bounds.height());
  }
}

bool Viewport::IsFullscreen() const {
  return fullscreen_ && fullscreen_->IsCurrent();
}

int CanEnterHostedFullscreen(content::WebContents* page) {
  if (!page || !page->GetUserData(views::CraHostedPageKey())) {
    return -1;
  }
  auto* viewport = Viewport::Get(*page);
  return viewport && viewport->CanEnterFullscreen();
}

int HostedFullscreenState(const content::WebContents* page) {
  if (!page || !page->GetUserData(views::CraHostedPageKey())) {
    return -1;
  }
  auto* viewport = Viewport::Get(*page);
  return viewport && viewport->IsFullscreen();
}

int DispatchHostedZoomKey(content::WebContents* page,
                          const input::NativeWebKeyboardEvent& event,
                          bool unhandled) {
  using Key = input::NativeWebKeyboardEvent;
  const int modifiers = event.GetModifiers();
  if (!hosted_zoom_key || unhandled || !event.os_event ||
      event.GetType() != Key::Type::kRawKeyDown ||
      !(modifiers & Key::kControlKey) ||
      (modifiers & (Key::kAltKey | Key::kAltGrKey | Key::kMetaKey |
                    Key::kIsComposing))) {
    return -1;
  }
  switch (event.windows_key_code) {
    case ui::VKEY_OEM_PLUS:
    case ui::VKEY_ADD:
    case ui::VKEY_OEM_MINUS:
    case ui::VKEY_SUBTRACT:
    case ui::VKEY_0:
    case ui::VKEY_NUMPAD0:
      break;
    default:
      return -1;
  }

  auto* live_page = LivePage(page);
  auto* viewport = live_page ? Viewport::Get(*live_page) : nullptr;
  const HWND child = viewport ? viewport->Window() : nullptr;
  const HWND owner = FullscreenRoot(child);
  if (!owner || owner != ::GetForegroundWindow() || !::IsWindowEnabled(owner) ||
      !::IsWindowVisible(child) || !::IsWindowEnabled(child) ||
      !ContainsFocus(child)) {
    return -1;
  }
  return hosted_zoom_key(owner, event.windows_key_code,
                         (modifiers & Key::kShiftKey) != 0,
                         (modifiers & Key::kIsAutoRepeat) != 0)
             ? 1
             : -1;
}

bool SetHostedFullscreen(content::WebContents* page,
                         bool enter,
                         int64_t display_id) {
  if (HostedFullscreenState(page) < 0) {
    return false;
  }
  auto* viewport = Viewport::Get(*page);
  if (!enter) {
    if (viewport) {
      viewport->ExitFullscreen(*page);
    }
    return true;
  }

  auto live_page = page->GetWeakPtr();
  const bool entered = viewport && viewport->EnterFullscreen(*page, display_id);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
          [](base::WeakPtr<content::WebContents> page, bool entered) {
            if (!page || page->IsBeingDestroyed() ||
                HostedFullscreenState(page.get()) != (entered ? 1 : 0)) {
              return;
            }
            if (!entered) {
              page->ExitFullscreen(false);
            } else if (auto* view = page->GetRenderWidgetHostView()) {
              if (auto* host = view->GetRenderWidgetHost()) {
                host->SynchronizeVisualProperties();
              }
            }
          },
          std::move(live_page), entered));
  return true;
}

}  // namespace

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedFirstMouse(
    CraHostedFirstMouseFn callback) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return 0;
  }
  viewport_input.first_mouse = callback;
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedPointer(
    CraHostedPointerFn callback) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return 0;
  }
  viewport_input.pointer = callback;
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedZoomKeys(
    CraHostedZoomKeyFn callback) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return 0;
  }
  hosted_zoom_key = callback;
  cra::g_key_event = callback ? &DispatchHostedZoomKey : nullptr;
  return 1;
}

namespace cra {

void InstallWindowsHostedFullscreenHooks() {
  g_can_enter_hosted_fullscreen = &CanEnterHostedFullscreen;
  g_hosted_fullscreen_state = &HostedFullscreenState;
  g_set_hosted_fullscreen = &SetHostedFullscreen;
}

}  // namespace cra

extern "C" __declspec(dllexport) int __cdecl CraAttachWindowsViewport(
    void* web_contents,
    void* parent_hwnd,
    int32_t x,
    int32_t y,
    int32_t width,
    int32_t height) {
  auto* page = LivePage(web_contents);
  const HWND parent = static_cast<HWND>(parent_hwnd);
  if (!page || !page->GetUserData(views::CraHostedPageKey()) ||
      !page->GetNativeView() || !IsAppParent(parent) || width <= 0 ||
      height <= 0) {
    return 0;
  }

  if (auto* existing = Viewport::Get(*page)) {
    if (const HWND child = existing->Window()) {
      return ::GetParent(child) == parent &&
             existing->Resize(x, y, width, height);
    }
    page->RemoveUserData(&kViewportKey);
  }

  auto viewport = std::make_unique<Viewport>(parent);
  const HWND child = viewport->Window();
  if (!child || ::GetParent(child) != parent ||
      !content::InstallCraViewportInput(child, &viewport_input) ||
      !viewport->Resize(x, y, width, height)) {
    return 0;
  }

  auto* attached = viewport.get();
  auto live_page = page->GetWeakPtr();
  page->SetUserData(&kViewportKey, std::move(viewport));
  attached->Attach(*page);
  return live_page && Viewport::Get(*live_page) == attached;
}

extern "C" __declspec(dllexport) int __cdecl CraResizeWindowsViewport(
    void* web_contents,
    int32_t x,
    int32_t y,
    int32_t width,
    int32_t height) {
  auto* page = LivePage(web_contents);
  auto* viewport = page ? Viewport::Get(*page) : nullptr;
  return viewport && viewport->Resize(x, y, width, height);
}

extern "C" __declspec(dllexport) int __cdecl CraShowWindowsViewport(
    void* web_contents,
    int visible) {
  auto* page = LivePage(web_contents);
  if (!page) {
    return 0;
  }
  auto live_page = page->GetWeakPtr();
  if (!visible && HostedFullscreenState(page) == 1) {
    page->ExitFullscreen(false);
  }
  auto* viewport = live_page ? Viewport::Get(*live_page) : nullptr;
  return viewport && viewport->Show(visible != 0);
}

extern "C" __declspec(dllexport) int __cdecl CraDetachWindowsViewport(
    void* web_contents) {
  auto* page = LivePage(web_contents);
  if (!page) {
    return 0;
  }
  auto live_page = page->GetWeakPtr();
  if (HostedFullscreenState(page) == 1) {
    page->ExitFullscreen(false);
  }
  if (live_page) {
    live_page->RemoveUserData(&kViewportKey);
  }
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraExitWindowsViewportFullscreen(
    void* web_contents) {
  auto* page = LivePage(web_contents);
  if (page && HostedFullscreenState(page) == 1) {
    page->ExitFullscreen(false);
    return 1;
  }
  return 0;
}

extern "C" __declspec(dllexport) int __cdecl CraRunFocusedPageEdit(
    void* web_contents, int command) {
  auto* page = LivePage(web_contents);
  auto* viewport = page ? Viewport::Get(*page) : nullptr;
  const HWND child = viewport ? viewport->Window() : nullptr;
  if (!child || ::GetAncestor(child, GA_ROOT) != ::GetForegroundWindow() ||
      !::IsWindowVisible(child) || !::IsWindowEnabled(child) || !ContainsFocus(child)) {
    return 0;
  }
  switch (command) {
    case kCraCheckFocus: break;
    case kCraUndo: page->Undo(); break;
    case kCraRedo: page->Redo(); break;
    case kCraCut: page->Cut(); break;
    case kCraCopy: page->Copy(); break;
    case kCraPaste: page->Paste(); break;
    case kCraPasteAndMatchStyle: page->PasteAndMatchStyle(); break;
    case kCraDelete: page->Delete(); break;
    case kCraSelectAll: page->SelectAll(); break;
    default: return 0;
  }
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraFocusWindowsViewport(
    void* web_contents,
    int focused) {
  auto* page = LivePage(web_contents);
  auto* viewport = page ? Viewport::Get(*page) : nullptr;
  const HWND child = viewport ? viewport->Window() : nullptr;
  if (!child) {
    return 0;
  }
  if (!focused) {
    return ReleaseViewportFocus(child);
  }
  const HWND root = ::GetAncestor(child, GA_ROOT);
  const HWND fullscreen_child =
      root ? static_cast<HWND>(::GetPropW(root, kFullscreenProperty)) : nullptr;
  if (!root || (fullscreen_child && fullscreen_child != child) ||
      root != ::GetForegroundWindow() || !::IsWindowVisible(child) ||
      !::IsWindowEnabled(child) || !::IsWindowEnabled(root)) {
    return 0;
  }

  auto live_page = page->GetWeakPtr();
  if (!ContainsFocus(child)) {
    ::SetFocus(child);
  }
  if (!live_page || Viewport::Get(*live_page) != viewport ||
      !ContainsFocus(child)) {
    return 0;
  }
  // The hosted Chromium tab follows the Cra viewport that actually took focus.
  // Its hidden Browser window stays hidden.
  cra::ActivateHostedTab(*live_page);
  if (!live_page || Viewport::Get(*live_page) != viewport ||
      !ContainsFocus(child)) {
    return 0;
  }
  live_page->Focus();
  return live_page && ContainsFocus(child);
}
