#include "cra/hosted_browser.h"

#include <vector>

#include "base/memory/weak_ptr.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "ui/base/base_window.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "ui/views/widget/widget.h"

namespace cra {

namespace {
views::Widget* BrowserWidget(const BrowserWindowInterface& browser) {
  const auto* window = browser.GetWindow();
  return window ? views::Widget::GetWidgetForNativeWindow(window->GetNativeWindow())
                : nullptr;
}
}  // namespace

BrowserWindowInterface* CreateHostedBrowser(Profile& profile) {
  auto* browser = CreateBrowserWindow(BrowserWindowCreateParams(profile, false));
  if (browser) {
    if (auto* widget = BrowserWidget(*browser)) {
      widget->SetNativeWindowProperty(views::kCraPageHostWindow, widget);
    }
  }
  return browser;
}

bool IsHostedBrowser(const BrowserWindowInterface& browser) {
  const auto* widget = BrowserWidget(browser);
  return widget && widget->GetNativeWindowProperty(views::kCraPageHostWindow);
}

void EndHostedIncognitoSession() {
  // Closing a window can change the collection. Record weak references first.
  std::vector<base::WeakPtr<BrowserWindowInterface>> hosts;
  auto* browsers = GlobalBrowserCollection::GetInstance();
  if (!browsers) {
    return;
  }
  browsers->ForEach([&](BrowserWindowInterface* browser) {
    if (!browser->IsDeleteScheduled() && browser->GetProfile()->IsOffTheRecord() &&
        IsHostedBrowser(*browser)) {
      hosts.push_back(browser->GetWeakPtr());
    }
    return true;
  });
  for (const auto& host : hosts) {
    if (host && !host->IsDeleteScheduled() && host->GetWindow()) {
      host->GetWindow()->Close();
    }
  }
}

}  // namespace cra
