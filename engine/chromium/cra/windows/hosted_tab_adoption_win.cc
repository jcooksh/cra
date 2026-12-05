#include "cra/windows/hosted_tab_adoption_win.h"

#include <map>
#include <memory>

#include "base/auto_reset.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/supports_user_data.h"
#include "base/scoped_observation.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/ui/browser_active_state_manager/browser_active_state_manager.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_collection_observer.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "components/tabs/public/tab_interface.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "cra/hosted_browser.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/base/base_window.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"
#include "url/url_constants.h"

namespace {

const void* OpenerKey() {
  static const char key = 0;
  return &key;
}

struct OpenerInfo final : base::SupportsUserData::Data {
  OpenerInfo(content::WebContents& source, const GURL& target)
      : source(source.GetWeakPtr()), target(target) {}
  const base::WeakPtr<content::WebContents> source;
  const GURL target;
};

const void* AwaitingNavigationKey() {
  static const char key = 0;
  return &key;
}

bool IsEmptyPage(const GURL& target) {
  return target.is_empty() || target.IsAboutBlank() ||
         (target.SchemeIs("chrome") &&
          (target.host() == "newtab" || target.host() == "new-tab-page"));
}

// windows.create may first produce an empty hidden window. Preserve its
// existing tab and window IDs while waiting for the first real navigation.
class AwaitingNavigation final : public base::SupportsUserData::Data,
                                 public content::WebContentsObserver {
 public:
  AwaitingNavigation(content::WebContents& page, base::OnceClosure ready)
      : content::WebContentsObserver(&page), ready_(std::move(ready)) {}

  void DidFinishNavigation(content::NavigationHandle* navigation) override {
    if (ready_ && navigation->HasCommitted() &&
        navigation->IsInPrimaryMainFrame() &&
        !IsEmptyPage(navigation->GetURL())) {
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::move(ready_));
    }
  }
 private:
  base::OnceClosure ready_;
};

class Adoption final : public BrowserCollectionObserver,
                       public TabStripModelObserver {
 public:
  void Configure(CraHostedTabAdopter adopter) {
    if (adopter_ == adopter) return;
    weak_factory_.InvalidateWeakPtrs();
    if (observation_.IsObserving()) observation_.Reset();
    for (auto& [strip, source] : sources_) strip->RemoveObserver(this);
    sources_.clear();
    adopter_ = adopter;
    if (!adopter_) return;
    auto* browsers = GlobalBrowserCollection::GetInstance();
    observation_.Observe(browsers);
    browsers->ForEach([&](BrowserWindowInterface* browser) {
      if (cra::IsHostedBrowser(*browser)) {
        const auto* window = browser->GetWindow();
        const auto* widget = window ? views::Widget::GetWidgetForNativeWindow(window->GetNativeWindow()) : nullptr;
        Watch(*browser, widget && widget->GetNativeWindowProperty(views::kCraStrayHostWindow));
      }
      return true;
    });
  }

  BrowserWindowInterface* Create(Profile& profile) {
    base::AutoReset<bool> own_browser(&creating_, true);
    return cra::CreateHostedBrowser(profile);
  }

  bool IsStray(BrowserWindowInterface& browser) const {
    const auto* window = browser.GetWindow();
    const auto* widget = window ? views::Widget::GetWidgetForNativeWindow(window->GetNativeWindow()) : nullptr;
    return widget && widget->GetNativeWindowProperty(views::kCraStrayHostWindow);
  }

  void Watch(BrowserWindowInterface& browser, bool stray) {
    auto* strip = browser.GetTabStripModel();
    if (!adopter_ || !strip || sources_.contains(strip)) return;
    sources_.emplace(strip, Source{browser.GetWeakPtr(), stray});
    strip->AddObserver(this);
  }

  void OnBrowserCreated(BrowserWindowInterface* browser) override {
    if (creating_ || browser->GetType() != BrowserWindowInterface::TYPE_NORMAL ||
        cra::IsHostedBrowser(*browser)) {
      return;
    }
    auto* window = browser->GetWindow();
    auto* widget = window ? views::Widget::GetWidgetForNativeWindow(window->GetNativeWindow()) : nullptr;
    if (!widget) return;
    // BrowserView will never show or activate this native window.
    widget->SetNativeWindowProperty(views::kCraPageHostWindow, widget);
    widget->SetNativeWindowProperty(views::kCraStrayHostWindow, widget);
    Watch(*browser, true);
  }

  void OnTabStripModelChanged(TabStripModel* model,
                               const TabStripModelChange& change,
                               const TabStripSelectionChange& selection) override {
    auto observed = sources_.find(model);
    if (observed == sources_.end() || change.type() != TabStripModelChange::kInserted) return;
    for (const auto& inserted : change.GetInsert()->contents) {
      auto* page = inserted.contents.get();
      // Cra already owns the pages it creates itself.
      if (!page || page->GetUserData(views::CraHostedPageKey())) continue;
      content::WebContents* opener = nullptr;
      if (auto* frame = page->GetOpener()) {
        opener = content::WebContents::FromRenderFrameHost(frame);
      }
      if (!opener) {
        if (auto* tab = model->GetOpenerOfTabAt(inserted.index)) opener = tab->GetContents();
      }
      const bool background = page != model->GetActiveWebContents();
      auto* previous = selection.old_contents.get();
      if (!previous && background) previous = model->GetActiveWebContents();
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&Adoption::Resolve, weak_factory_.GetWeakPtr(),
                                    observed->second, page->GetWeakPtr(),
                                    opener ? opener->GetWeakPtr() : base::WeakPtr<content::WebContents>(),
                                    previous ? previous->GetWeakPtr() : base::WeakPtr<content::WebContents>(),
                                    opener != nullptr, background));
    }
  }

  void OnTabStripModelDestroyed(TabStripModel* model) override { sources_.erase(model); }

 private:
  struct Source {
    base::WeakPtr<BrowserWindowInterface> browser;
    bool stray;
  };

  void Resolve(Source source,
               base::WeakPtr<content::WebContents> page,
               base::WeakPtr<content::WebContents> opener,
               base::WeakPtr<content::WebContents> previous,
               bool had_opener, bool background) {
    if (!adopter_ || !source.browser || !page || page->IsBeingDestroyed() ||
        browser_shutdown::IsTryingToQuit() ||
        browser_shutdown::HasShutdownStarted()) {
      return;
    }
    auto* model = source.browser->GetTabStripModel();
    if (!model || model->GetIndexOfWebContents(page.get()) == TabStripModel::kNoTab ||
        page->GetUserData(views::CraHostedPageKey())) {
      return;
    }
    GURL target = page->GetVisibleURL();
    if (const auto* pending = page->GetController().GetPendingEntry()) {
      target = pending->GetURL();
    }
    if (auto* signal = static_cast<OpenerInfo*>(page->GetUserData(OpenerKey()))) {
      target = signal->target;
      opener = signal->source;
      had_opener = true;
      page->RemoveUserData(OpenerKey());
    }
    if (source.stray && IsEmptyPage(target)) {
      page->SetUserData(AwaitingNavigationKey(), std::make_unique<AwaitingNavigation>(
          *page, base::BindOnce(&Adoption::Resolve, weak_factory_.GetWeakPtr(),
                                source, page, opener, previous, had_opener, background)));
      return;
    }
    page->RemoveUserData(AwaitingNavigationKey());
    if (target.is_empty()) target = GURL(url::kAboutBlankURL);
    const CraHostedTabRoute route = source.stray ? CraHostedStrayTab :
        had_opener ? CraHostedPopup : CraHostedExtensionTab;
    if (cra::AdoptHostedTab(*page, had_opener ? opener.get() : previous.get(),
                            target, background, route, adopter_)) {
      return;
    }
    if (source.browser && page &&
        source.browser->GetTabStripModel()->GetIndexOfWebContents(page.get()) != TabStripModel::kNoTab) {
      chrome::CloseWebContents(source.browser.get(), page.get(), /*add_to_history=*/false);
    }
  }

  CraHostedTabAdopter adopter_ = nullptr;
  bool creating_ = false;
  std::map<TabStripModel*, Source> sources_;
  base::ScopedObservation<GlobalBrowserCollection, BrowserCollectionObserver> observation_{this};
  base::WeakPtrFactory<Adoption> weak_factory_{this};
};

Adoption& GetAdoption() {
  static base::NoDestructor<Adoption> adoption;
  return *adoption;
}

}  // namespace

int __cdecl CraConfigureHostedTabAdoption(CraHostedTabAdopter adopter) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) return 0;
  GetAdoption().Configure(adopter);
  return 1;
}

BrowserWindowInterface* cra::CreateObservedHostedBrowser(Profile& profile) {
  return GetAdoption().Create(profile);
}

bool cra::IsObservedStrayBrowser(BrowserWindowInterface& browser) {
  return GetAdoption().IsStray(browser);
}

void cra::ObserveHostedTabStrip(BrowserWindowInterface& browser) {
  GetAdoption().Watch(browser, GetAdoption().IsStray(browser));
}

void cra::RecordHostedTabOpener(content::WebContents& page,
                               content::WebContents& source,
                               const GURL& target) {
  page.SetUserData(OpenerKey(), std::make_unique<OpenerInfo>(source, target));
}

void cra::ActivateHostedTab(content::WebContents& page) {
  auto* browsers = GlobalBrowserCollection::GetInstance();
  auto* browser = browsers->FindBrowserWithTab(&page);
  if (!browser || !cra::IsHostedBrowser(*browser) || browser->IsDeleteScheduled()) {
    return;
  }

  auto* model = browser->GetTabStripModel();
  const int index = model->GetIndexOfWebContents(&page);
  if (index == TabStripModel::kNoTab) return;
  const auto live_browser = browser->GetWeakPtr();
  if (model->active_index() != index) model->ActivateTabAt(index);
  if (!live_browser) return;

  auto* previous = browsers->GetLastActiveBrowser();
  if (previous == live_browser.get()) return;
  if (previous && cra::IsHostedBrowser(*previous)) {
    BrowserActiveStateManager::From(previous)->DidBecomeInactive();
  }
  if (!live_browser) return;
  auto* state = BrowserActiveStateManager::From(live_browser.get());
  if (state->IsActive()) state->DidBecomeInactive();
  if (live_browser) BrowserActiveStateManager::From(live_browser.get())->DidBecomeActive();
}
