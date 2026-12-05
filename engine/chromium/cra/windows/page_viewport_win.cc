#include "cra/windows/page_viewport_win.h"

#include <windows.h>

#include <memory>
#include <utility>

#include "base/supports_user_data.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/cra_viewport_input_win.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/view_tracker.h"
#include "ui/views/widget/desktop_aura/desktop_native_widget_aura.h"
#include "ui/views/widget/desktop_aura/desktop_window_tree_host_win.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"

namespace {

const int kViewportKey = 0;
content::CraViewportInput viewport_input = {};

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

class Viewport final : public base::SupportsUserData::Data {
 public:
  explicit Viewport(HWND parent);
  ~Viewport() override;

  static Viewport* Get(content::WebContents& page);

  HWND Window() const;
  bool Resize(int32_t x, int32_t y, int32_t width, int32_t height);
  bool Show(bool visible);
  void Attach(content::WebContents& page);

 private:
  std::unique_ptr<views::Widget> widget_;
  views::ViewTracker view_;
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
  if (view_.view()) {
    static_cast<views::WebView*>(view_.view())->SetWebContents(nullptr);
  }
}

Viewport* Viewport::Get(content::WebContents& page) {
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
  return child && width > 0 && height > 0 &&
         ::SetWindowPos(child, nullptr, x, y, width, height,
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
  auto* viewport = page ? Viewport::Get(*page) : nullptr;
  return viewport && viewport->Show(visible != 0);
}

extern "C" __declspec(dllexport) int __cdecl CraDetachWindowsViewport(
    void* web_contents) {
  auto* page = LivePage(web_contents);
  if (!page) {
    return 0;
  }
  page->RemoveUserData(&kViewportKey);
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
  if (!root || root != ::GetForegroundWindow() || !::IsWindowVisible(child) ||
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
  live_page->Focus();
  return live_page && ContainsFocus(child);
}
