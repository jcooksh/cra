#include "cra/web_app_registry.h"

#include <map>
#include <memory>
#include <optional>
#include <utility>

#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/no_destructor.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/web_applications/app_browser_controller.h"
#include "chrome/browser/web_applications/mojom/user_display_mode.mojom.h"
#include "chrome/browser/web_applications/web_app_command_scheduler.h"
#include "chrome/browser/web_applications/web_app_filter.h"
#include "chrome/browser/web_applications/web_app_install_info.h"
#include "chrome/browser/web_applications/web_app_install_params.h"
#include "chrome/browser/web_applications/web_app_provider.h"
#include "chrome/browser/web_applications/web_app_registrar.h"
#include "components/tabs/public/tab_interface.h"
#include "components/webapps/browser/install_result_code.h"
#include "components/webapps/browser/installable/installable_metrics.h"
#include "components/webapps/browser/uninstall_result_code.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/web_contents.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/codec/png_codec.h"

namespace cra {
namespace {

web_app::WebAppProvider* ProviderFor(Profile* profile) {
  if (!profile || !profile->IsRegularProfile()) {
    return nullptr;
  }
  auto* provider = web_app::WebAppProvider::GetForWebApps(profile);
  return provider && provider->on_registry_ready().is_signaled() ? provider : nullptr;
}

// Chromium owns one pending record per command until it reports success,
// failure or cancellation. The page index is only used to match the sheet.
struct PendingInstall {
  base::OnceCallback<void(std::optional<WebAppInstallPreview>)> ready;
  base::OnceCallback<void(std::optional<webapps::AppId>)> done;
  std::unique_ptr<web_app::WebAppInstallInfo> info;
  web_app::WebAppInstallationAcceptanceCallback accept;
};

std::map<content::WebContents*, PendingInstall*>& Pending() {
  static base::NoDestructor<std::map<content::WebContents*, PendingInstall*>> installs;
  return *installs;
}

std::optional<std::vector<uint8_t>> LargestIconPNG(const web_app::WebAppInstallInfo& info) {
  const SkBitmap* largest = nullptr;
  for (const auto& [size, bitmap] : info.icon_bitmaps.any) {
    if (!largest || bitmap.width() > largest->width()) {
      largest = &bitmap;
    }
  }
  return largest ? gfx::PNGCodec::EncodeBGRASkBitmap(*largest, /*discard_transparency=*/false)
                 : std::nullopt;
}

void Decline(PendingInstall* pending) {
  if (pending->accept) {
    std::move(pending->accept).Run(false, std::move(pending->info), base::DoNothing());
  }
}

WebAppLinkCallback& LinkCallback() {
  static base::NoDestructor<WebAppLinkCallback> callback;
  return *callback;
}

// The app `contents` is a page of, when it is in an app's window (not a Cra tab, not a pop-up).
const web_app::AppBrowserController* AppWindowOf(content::WebContents* contents) {
  tabs::TabInterface* tab = tabs::TabInterface::MaybeGetFromContents(contents);
  BrowserWindowInterface* window = tab ? tab->GetBrowserWindowInterface() : nullptr;
  if (!window || !web_app::AppBrowserController::IsWebApp(window)) {
    return nullptr;
  }
  return web_app::AppBrowserController::From(window);
}

// A link clicked in an app's window that leaves the app's own pages (Discussion #470: "links stay in the app"
// is a setting, and by default another site opens in Cra). Only a click's own link: a redirect, a sign-in the
// page starts by itself or a form keeps the app working in its window, as in Chrome.
class WebAppLinkThrottle : public content::NavigationThrottle {
 public:
  explicit WebAppLinkThrottle(content::NavigationThrottleRegistry& registry)
      : content::NavigationThrottle(registry) {}

  ThrottleCheckResult WillStartRequest() override {
    content::NavigationHandle* handle = navigation_handle();
    content::WebContents* contents = handle->GetWebContents();
    ui::PageTransition transition = handle->GetPageTransition();
    if (!LinkCallback() || !handle->IsInPrimaryMainFrame() || !handle->IsRendererInitiated() ||
        !handle->HasUserGesture() || handle->IsPost() || contents->GetController().IsInitialNavigation() ||
        !ui::PageTransitionCoreTypeIs(transition, ui::PAGE_TRANSITION_LINK) ||
        (transition & ui::PAGE_TRANSITION_FORWARD_BACK) || !handle->GetURL().SchemeIsHTTPOrHTTPS()) {
      return PROCEED;
    }
    const web_app::AppBrowserController* app = AppWindowOf(contents);
    Profile* profile = Profile::FromBrowserContext(contents->GetBrowserContext());
    web_app::WebAppProvider* provider = ProviderFor(profile);
    if (!app || !provider) {
      return PROCEED;
    }
    GURL scope = provider->registrar_unsafe().GetAppScope(app->app_id());
    if (LinkCallback().Run(handle->GetURL(), scope, *profile)) {
      return CANCEL_AND_IGNORE;
    }
    return PROCEED;
  }

  const char* GetNameForLogging() override { return "CraWebAppLinkThrottle"; }
};

}  // namespace

void SetWebAppLinkCallback(WebAppLinkCallback handler) {
  LinkCallback() = std::move(handler);
}

void AddInstalledWebAppThrottle(content::NavigationThrottleRegistry& registry) {
  if (LinkCallback() && AppWindowOf(registry.GetNavigationHandle().GetWebContents())) {
    registry.AddThrottle(std::make_unique<WebAppLinkThrottle>(registry));
  }
}

void ReadWebAppInstall(content::WebContents* contents,
                       base::OnceCallback<void(std::optional<WebAppInstallPreview>)> ready) {
  auto* provider = ProviderFor(contents ? Profile::FromBrowserContext(contents->GetBrowserContext()) : nullptr);
  if (!provider) {
    std::move(ready).Run(std::nullopt);
    return;
  }
  if (auto found = Pending().find(contents); found != Pending().end()) {
    auto* previous = found->second;
    Pending().erase(found);
    Decline(previous);
  }
  auto owner = std::make_unique<PendingInstall>();
  owner->ready = std::move(ready);
  auto* pending = owner.get();
  Pending()[contents] = pending;
  provider->scheduler().FetchManifestAndInstall(
      webapps::WebappInstallSource::MENU_BROWSER_TAB, contents->GetWeakPtr(),
      base::BindOnce(
          [](content::WebContents* contents, PendingInstall* pending,
             base::WeakPtr<web_app::WebAppScreenshotFetcher>, content::WebContents*,
             std::unique_ptr<web_app::WebAppInstallInfo> info,
             web_app::WebAppInstallationAcceptanceCallback accept) {
            const auto found = Pending().find(contents);
            if (found == Pending().end() || found->second != pending || !info) {
              std::move(accept).Run(false, std::move(info), base::DoNothing());
              return;
            }
            WebAppInstallPreview preview{info->title.value(), info->start_url().spec(), info->scope.spec(),
                                        !info->is_diy_app, LargestIconPNG(*info)};
            pending->info = std::move(info);
            pending->accept = std::move(accept);
            std::move(pending->ready).Run(std::move(preview));
          }, contents, pending),
      base::BindOnce(
          [](content::WebContents* contents, std::unique_ptr<PendingInstall> pending,
             const webapps::AppId& id, webapps::InstallResultCode code) {
            auto found = Pending().find(contents);
            if (found != Pending().end() && found->second == pending.get()) {
              Pending().erase(found);
            }
            if (pending->ready) {
              std::move(pending->ready).Run(std::nullopt);
            }
            if (pending->done) {
              std::move(pending->done).Run(webapps::IsSuccess(code) && !id.empty()
                                               ? std::make_optional(id)
                                               : std::nullopt);
            }
          }, contents, std::move(owner)),
      web_app::FallbackBehavior::kUseFallbackInfoWhenNotInstallable);
}

void CompleteWebAppInstall(content::WebContents* contents, std::u16string name,
                           base::OnceCallback<void(std::optional<webapps::AppId>)> done) {
  auto found = Pending().find(contents);
  if (found == Pending().end() || !found->second->accept || !found->second->info) {
    std::move(done).Run(std::nullopt);
    return;
  }
  auto* pending = found->second;
  pending->done = std::move(done);
  if (name.empty()) {
    Decline(pending);
    return;
  }
  pending->info->title = std::move(name);
  pending->info->user_display_mode = web_app::mojom::UserDisplayMode::kStandalone;
  // Cra keeps the source tab and opens the app separately after install.
  std::move(pending->accept).Run(true, std::move(pending->info), base::DoNothing());
}

void VisitInstalledWebApps(Profile* profile, WebAppVisitor visit) {
  auto* provider = ProviderFor(profile);
  if (!provider) {
    return;
  }
  const auto& registrar = provider->registrar_unsafe();
  for (const auto& id : registrar.GetAppIds(web_app::WebAppFilter::InstalledInChrome())) {
    visit(id, registrar.GetAppShortName(id), registrar.GetAppStartUrl(id), registrar.GetAppScope(id));
  }
}

void RemoveInstalledWebApp(Profile* profile, const webapps::AppId& id, base::OnceCallback<void(bool)> done) {
  auto* provider = ProviderFor(profile);
  if (!provider || id.empty() ||
      !provider->registrar_unsafe().AppMatches(id, web_app::WebAppFilter::InstalledInChrome())) {
    std::move(done).Run(false);
    return;
  }
  provider->scheduler().RemoveUserUninstallableManagements(
      id, webapps::WebappUninstallSource::kAppMenu,
      base::BindOnce([](base::OnceCallback<void(bool)> done, webapps::UninstallResultCode result) {
        std::move(done).Run(webapps::UninstallSucceeded(result));
      }, std::move(done)));
}

bool OpenInstalledWebApp(Profile* profile, const webapps::AppId& id) {
  auto* provider = ProviderFor(profile);
  if (!provider || id.empty() ||
      !provider->registrar_unsafe().AppMatches(id, web_app::WebAppFilter::InstalledInChrome())) {
    return false;
  }
  provider->scheduler().LaunchApp(id, std::nullopt, base::DoNothing());
  return true;
}

}  // namespace cra
