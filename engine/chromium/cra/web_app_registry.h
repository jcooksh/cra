#ifndef CRA_WEB_APP_REGISTRY_H_
#define CRA_WEB_APP_REGISTRY_H_

#include <stdint.h>

#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "base/functional/callback.h"
#include "base/functional/function_ref.h"
#include "components/webapps/common/web_app_id.h"

class GURL;
class Profile;

namespace content {
class NavigationThrottleRegistry;
class WebContents;
}

namespace cra {

struct WebAppInstallPreview {
  std::u16string name;
  std::string start_url;
  std::string scope;
  bool has_manifest;
  std::optional<std::vector<uint8_t>> icon_png;
};
void ReadWebAppInstall(content::WebContents* contents,
                       base::OnceCallback<void(std::optional<WebAppInstallPreview>)> ready);
void CompleteWebAppInstall(content::WebContents* contents, std::u16string name,
                           base::OnceCallback<void(std::optional<webapps::AppId>)> done);

using WebAppVisitor = base::FunctionRef<void(const webapps::AppId&, std::string_view, const GURL&, const GURL&)>;
void VisitInstalledWebApps(Profile* profile, WebAppVisitor visit);
void RemoveInstalledWebApp(Profile* profile, const webapps::AppId& id, base::OnceCallback<void(bool)> done);
bool OpenInstalledWebApp(Profile* profile, const webapps::AppId& id);

using WebAppLinkCallback = base::RepeatingCallback<bool(const GURL&, const GURL&, Profile&)>;
void SetWebAppLinkCallback(WebAppLinkCallback callback);
void AddInstalledWebAppThrottle(content::NavigationThrottleRegistry& registry);

}  // namespace cra

#endif  // CRA_WEB_APP_REGISTRY_H_
