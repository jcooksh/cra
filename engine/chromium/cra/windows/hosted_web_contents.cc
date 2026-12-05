#include "cra/windows/hosted_web_contents.h"

#include <memory>
#include <utility>

#include "base/files/file_path.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/unload_controller.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/reload_type.h"
#include "content/public/browser/web_contents.h"
#include "cra/hosted_browser.h"
#include "ui/base/page_transition_types.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "url/gurl.h"

struct CraWindowsPage {
  explicit CraWindowsPage(base::WeakPtr<content::WebContents> page)
      : contents(std::move(page)) {}

  base::WeakPtr<content::WebContents> contents;
};

namespace {

Profile* FindProfile(const wchar_t* folder) {
  const auto name = base::FilePath(folder ? folder : L"Default");
  if (name.empty() || name.IsAbsolute() || name.ReferencesParent() ||
      name != name.BaseName() || name.value() == L".") {
    return nullptr;
  }
  auto* manager = g_browser_process->profile_manager();
  return manager ? manager->GetProfileByPath(manager->user_data_dir().Append(name))
                 : nullptr;
}

BrowserWindowInterface* FindOrCreateHost(Profile& profile) {
  BrowserWindowInterface* result = nullptr;
  GlobalBrowserCollection::GetInstance()->ForEach([&](BrowserWindowInterface* candidate) {
    if (candidate->GetProfile() != &profile || !cra::IsHostedBrowser(*candidate) ||
        candidate->IsDeleteScheduled() ||
        UnloadController::From(candidate)->is_attempting_to_close_browser()) {
      return true;
    }
    result = candidate;
    return false;
  });
  return result ? result : cra::CreateHostedBrowser(profile);
}

}  // namespace

CraWindowsPage* __cdecl CraCreateHostedWebContents(const wchar_t* profile_folder,
                                                  int off_the_record) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || !g_browser_process ||
      browser_shutdown::IsTryingToQuit() || browser_shutdown::HasShutdownStarted()) {
    return nullptr;
  }
  auto* profile = FindProfile(profile_folder);
  if (!profile) {
    return nullptr;
  }
  if (off_the_record) {
    profile = profile->GetPrimaryOTRProfile(/*create_if_needed=*/true);
    if (!profile) {
      return nullptr;
    }
  }
  auto* host = FindOrCreateHost(*profile);
  if (!host || !cra::IsHostedBrowser(*host)) {
    return nullptr;
  }

  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  page->SetUserData(views::CraHostedPageKey(), std::make_unique<base::SupportsUserData::Data>());
  auto handle = std::make_unique<CraWindowsPage>(page->GetWeakPtr());
  host->GetTabStripModel()->AppendWebContents(std::move(page), /*foreground=*/false);
  return handle->contents ? handle.release() : nullptr;
}

void* __cdecl CraGetHostedWebContents(CraWindowsPage* page) {
  return page && content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)
             ? page->contents.get()
             : nullptr;
}

int __cdecl CraNavigateHostedWebContents(CraWindowsPage* page,
                                          enum CraPageNavigation action,
                                          const char* utf8_url) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || browser_shutdown::IsTryingToQuit() || browser_shutdown::HasShutdownStarted()) {
    return 0;
  }
  auto& navigation = contents->GetController();
  switch (action) {
    case CraPageLoad: {
      GURL target(utf8_url ? utf8_url : "");
      if (!target.is_valid()) {
        return 0;
      }
      content::NavigationController::LoadURLParams params(target);
      params.transition_type = ui::PAGE_TRANSITION_TYPED;
      return !!navigation.LoadURLWithParams(params);
    }
    case CraPageGoBack:
      if (!navigation.CanGoBack()) {
        return 0;
      }
      navigation.GoBack();
      return 1;
    case CraPageGoForward:
      if (!navigation.CanGoForward()) {
        return 0;
      }
      navigation.GoForward();
      return 1;
    case CraPageReload:
      navigation.Reload(content::ReloadType::NORMAL, true);
      return 1;
    case CraPageReloadIgnoringCache:
      navigation.Reload(content::ReloadType::BYPASSING_CACHE, true);
      return 1;
    case CraPageStop:
      contents->Stop();
      return 1;
  }
  return 0;
}

void __cdecl CraCloseHostedWebContents(CraWindowsPage* page) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents) {
    return;
  }
  if (auto* host = GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents)) {
    chrome::CloseWebContents(host, contents, /*add_to_history=*/true);
  }
}

void __cdecl CraReleaseHostedWebContents(CraWindowsPage* page) {
  delete page;
}
