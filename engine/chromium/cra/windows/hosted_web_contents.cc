#include "cra/windows/hosted_web_contents.h"

#include <memory>
#include <string>
#include <utility>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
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
#include "content/public/browser/media_session.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/reload_type.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "cra/hosted_browser.h"
#include "net/base/net_errors.h"
#include "ui/base/page_transition_types.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "url/gurl.h"

struct CraWindowsPage final : public content::WebContentsObserver {
  explicit CraWindowsPage(content::WebContents* page);
  ~CraWindowsPage() override;

  void SetObserver(void* context, CraPageObserver callback);
  void DidStartNavigation(content::NavigationHandle* handle) override;
  void DidFinishNavigation(content::NavigationHandle* handle) override;
  void DidStartLoading() override;
  void DidStopLoading() override;
  void DidFinishLoad(content::RenderFrameHost* frame, const GURL& url) override;
  void TitleWasSet(content::NavigationEntry* entry) override;
  void WebContentsDestroyed() override;

  base::WeakPtr<content::WebContents> contents;

 private:
  struct Event {
    int kind;
    std::string url;
    std::string title;
    bool can_back;
    bool can_forward;
    int status;
  };

  void Notify(CraPageEvent kind, const GURL* target = nullptr, int status = 0);
  void Deliver(Event event);

  raw_ptr<void> context_ = nullptr;
  CraPageObserver observer_ = nullptr;
  base::WeakPtrFactory<CraWindowsPage> weak_factory_{this};
};

CraWindowsPage::CraWindowsPage(content::WebContents* page)
    : content::WebContentsObserver(page), contents(page->GetWeakPtr()) {}

CraWindowsPage::~CraWindowsPage() = default;

void CraWindowsPage::SetObserver(void* context, CraPageObserver callback) {
  weak_factory_.InvalidateWeakPtrs();
  context_ = callback ? context : nullptr;
  observer_ = callback;
}

void CraWindowsPage::DidStartNavigation(content::NavigationHandle* handle) {
  if (handle->IsInPrimaryMainFrame() && !handle->IsSameDocument()) {
    Notify(CraPageNavigationStarted, &handle->GetURL());
  }
}

void CraWindowsPage::DidFinishNavigation(content::NavigationHandle* handle) {
  if (!handle->IsInPrimaryMainFrame()) {
    return;
  }
  if (handle->HasCommitted()) {
    Notify(CraPageCommitted);
  }
  const int error = handle->GetNetErrorCode();
  if (error != net::OK && error != net::ERR_ABORTED) {
    Notify(CraPageLoadFailed, &handle->GetURL(), error);
  }
}

void CraWindowsPage::DidStartLoading() {
  Notify(CraPageLoadingStarted);
}

void CraWindowsPage::DidStopLoading() {
  Notify(CraPageLoadingStopped);
}

void CraWindowsPage::DidFinishLoad(content::RenderFrameHost* frame,
                                   const GURL& url) {
  if (frame->IsInPrimaryMainFrame() && contents && !contents->IsBeingDestroyed()) {
    auto* entry = contents->GetController().GetLastCommittedEntry();
    Notify(CraPageLoadFinished, nullptr, entry ? entry->GetHttpStatusCode() : 0);
  }
}

void CraWindowsPage::TitleWasSet(content::NavigationEntry* entry) {
  Notify(CraPageTitleChanged);
}

void CraWindowsPage::WebContentsDestroyed() {
  contents.reset();
  Notify(CraPageClosed);
}

void CraWindowsPage::Notify(CraPageEvent kind,
                             const GURL* target,
                             int status) {
  if (!observer_ || !base::SequencedTaskRunner::HasCurrentDefault()) {
    return;
  }
  Event event{kind, {}, {}, false, false, status};
  if (kind != CraPageClosed) {
    if (!contents || contents->IsBeingDestroyed()) {
      return;
    }
    event.url = (target ? *target : contents->GetVisibleURL()).spec();
    event.title = base::UTF16ToUTF8(contents->GetTitle());
    auto& navigation = contents->GetController();
    event.can_back = navigation.CanGoBack();
    event.can_forward = navigation.CanGoForward();
  }
  // App callbacks can release a page. Deliver after Chromium leaves its
  // observer stack. Replacing the observer cancels older notifications.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&CraWindowsPage::Deliver,
                                weak_factory_.GetWeakPtr(), std::move(event)));
}

void CraWindowsPage::Deliver(Event event) {
  if (observer_ && (contents || event.kind == CraPageClosed)) {
    observer_(context_.get(), event.kind, event.url.empty() ? nullptr : event.url.c_str(),
              event.title.empty() ? nullptr : event.title.c_str(), event.can_back,
              event.can_forward, event.status);
  }
}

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
  auto handle = std::make_unique<CraWindowsPage>(page.get());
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

int __cdecl CraObserveHostedWebContents(CraWindowsPage* page,
                                         void* context,
                                         CraPageObserver callback) {
  if (!page || !content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      (callback && !page->contents)) {
    return 0;
  }
  page->SetObserver(context, callback);
  return 1;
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

int __cdecl CraHostedMediaIsPlaying(void) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || browser_shutdown::HasShutdownStarted()) {
    return -1;
  }
  auto* browsers = GlobalBrowserCollection::GetInstance();
  if (!browsers) {
    return -1;
  }
  bool playing = false;
  browsers->ForEach([&](BrowserWindowInterface* browser) {
    if (!cra::IsHostedBrowser(*browser)) {
      return true;
    }
    auto* tabs = browser->GetTabStripModel();
    for (int index = 0; index < tabs->count(); ++index) {
      auto* contents = tabs->GetWebContentsAt(index);
      if (!contents->GetUserData(views::CraHostedPageKey())) {
        continue;
      }
      if (contents->IsCurrentlyAudible()) {
        playing = true;
        return false;
      }
      if (auto* session = content::MediaSession::GetIfExists(contents)) {
        auto info = session->GetMediaSessionInfoSync();
        if (info && info->playback_state == media_session::mojom::MediaPlaybackState::kPlaying) {
          playing = true;
          return false;
        }
      }
    }
    return true;
  });
  return playing ? 1 : 0;
}
