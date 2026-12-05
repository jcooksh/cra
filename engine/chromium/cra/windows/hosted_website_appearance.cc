#include "cra/windows/hosted_website_appearance.h"

#include <map>
#include <memory>

#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_multi_source_observation.h"
#include "base/scoped_observation.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/web_contents.h"
#include "cra/hosted_browser.h"
#include "ui/views/controls/webview/cra_hosted_page.h"

namespace {

using Mode = ThemeService::BrowserColorScheme;
static_assert(static_cast<int>(Mode::kSystem) == 0);
static_assert(static_cast<int>(Mode::kLight) == 1);
static_assert(static_cast<int>(Mode::kDark) == 2);

ProfileManager* LiveManager() {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || !g_browser_process ||
      browser_shutdown::IsTryingToQuit() ||
      browser_shutdown::HasShutdownStarted()) {
    return nullptr;
  }
  return g_browser_process->profile_manager();
}

int HostedColorScheme(content::WebContents* contents) {
  if (!contents || !contents->GetUserData(views::CraHostedPageKey())) {
    return -1;
  }
  Profile* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
  auto* themes = ThemeServiceFactory::GetForProfile(profile);
  return themes ? static_cast<int>(themes->GetBrowserColorScheme()) : -1;
}

void RefreshHostedPages() {
  GlobalBrowserCollection::GetInstance()->ForEach([](BrowserWindowInterface* browser) {
    if (!cra::IsHostedBrowser(*browser)) {
      return true;
    }
    TabStripModel* tabs = browser->GetTabStripModel();
    for (int index = 0; index < tabs->count(); ++index) {
      auto* contents = tabs->GetWebContentsAt(index);
      if (contents->GetUserData(views::CraHostedPageKey())) {
        contents->NotifyPreferencesChanged();
      }
    }
    return true;
  });
}

class HostedWebsiteAppearance final : public ProfileManagerObserver,
                                      public ProfileObserver {
 public:
  void Set(ProfileManager& manager, Mode mode) {
    mode_ = mode;
    cra::g_hosted_website_color_scheme = &HostedColorScheme;
    if (!manager_.IsObserving()) {
      manager_.Observe(&manager);
      for (Profile* profile : manager.GetLoadedProfiles()) {
        OnProfileAdded(profile);
      }
    } else {
      for (const auto& [profile, registrar] : profiles_) {
        Apply(*profile);
      }
    }
    RefreshHostedPages();
  }

  Mode mode() const { return mode_; }

  void Observe(CraHostedWebsiteAppearanceChanged observer) {
    notification_.InvalidateWeakPtrs();
    observer_ = observer;
  }

 private:
  void OnProfileAdded(Profile* profile) override {
    if (!profile->IsRegularProfile() || profiles_.contains(profile)) {
      return;
    }
    Apply(*profile);
    auto registrar = std::make_unique<PrefChangeRegistrar>();
    registrar->Init(profile->GetPrefs());
    registrar->Add(prefs::kBrowserColorScheme,
                   base::BindRepeating(&HostedWebsiteAppearance::PreferenceChanged,
                                       base::Unretained(this), base::Unretained(profile)));
    profiles_.emplace(profile, std::move(registrar));
    profile_observations_.AddObservation(profile);
  }

  void OnProfileManagerDestroying() override {
    Observe(nullptr);
    cra::g_hosted_website_color_scheme = nullptr;
    profiles_.clear();
    profile_observations_.RemoveAllObservations();
    manager_.Reset();
  }

  void OnProfileWillBeDestroyed(Profile* profile) override {
    profiles_.erase(profile);
    profile_observations_.RemoveObservation(profile);
  }

  void Apply(Profile& profile) {
    auto* theme = ThemeServiceFactory::GetForProfile(&profile);
    if (theme && theme->GetBrowserColorScheme() != mode_) {
      theme->SetBrowserColorScheme(mode_);
    }
  }

  void PreferenceChanged(Profile* profile) {
    auto* theme = ThemeServiceFactory::GetForProfile(profile);
    if (!theme || !LiveManager()) {
      return;
    }
    auto mode = theme->GetBrowserColorScheme();
    if (mode == mode_) {
      return;
    }
    Set(*manager_.GetSource(), mode);
    if (observer_) {
      notification_.InvalidateWeakPtrs();
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&HostedWebsiteAppearance::Deliver,
                                    notification_.GetWeakPtr(), mode));
    }
  }

  void Deliver(Mode mode) {
    if (observer_ && mode_ == mode && LiveManager()) {
      observer_(static_cast<int>(mode));
    }
  }

  Mode mode_ = Mode::kSystem;
  CraHostedWebsiteAppearanceChanged observer_ = nullptr;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> manager_{this};
  base::ScopedMultiSourceObservation<Profile, ProfileObserver>
      profile_observations_{this};
  std::map<Profile*, std::unique_ptr<PrefChangeRegistrar>> profiles_;
  base::WeakPtrFactory<HostedWebsiteAppearance> notification_{this};
};

HostedWebsiteAppearance& Appearance() {
  static base::NoDestructor<HostedWebsiteAppearance> appearance;
  return *appearance;
}

}  // namespace

int __cdecl CraSetHostedWebsiteAppearance(int mode) {
  auto* manager = LiveManager();
  if (!manager || mode < 0 || mode > 2) {
    return 0;
  }
  Appearance().Set(*manager, static_cast<Mode>(mode));
  return 1;
}

int __cdecl CraGetHostedWebsiteAppearance() {
  return LiveManager() ? static_cast<int>(Appearance().mode()) : -1;
}

void __cdecl CraObserveHostedWebsiteAppearance(
    CraHostedWebsiteAppearanceChanged callback) {
  if (LiveManager()) {
    Appearance().Observe(callback);
  }
}
