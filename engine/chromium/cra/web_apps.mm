#import "cra/web_apps.h"

#include "cra/web_app_registry.h"

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "url/gurl.h"

namespace cra {

void SetWebAppLinkHandler(WebAppLinkHandler handler) {
  SetWebAppLinkCallback(handler ? base::BindRepeating(
      ^bool(const GURL& url, const GURL& scope, Profile& profile) {
        return handler(base::SysUTF8ToNSString(url.spec()), base::SysUTF8ToNSString(scope.spec()),
                       base::SysUTF8ToNSString(profile.GetBaseName().value()));
      }) : WebAppLinkCallback());
}

void AddWebAppNavigationThrottle(content::NavigationThrottleRegistry& registry) {
  AddInstalledWebAppThrottle(registry);
}

void PrepareWebAppInstall(content::WebContents* contents, WebAppInstallReady ready) {
  ReadWebAppInstall(contents, base::BindOnce(^(std::optional<WebAppInstallPreview> preview) {
    if (!preview) {
      ready(nil);
      return;
    }
    NSMutableDictionary* row = [@{
      @"name" : base::SysUTF16ToNSString(preview->name),
      @"startURL" : base::SysUTF8ToNSString(preview->start_url),
      @"scope" : base::SysUTF8ToNSString(preview->scope),
      @"hasManifest" : @(preview->has_manifest),
    } mutableCopy];
    if (const auto& png = preview->icon_png) {
      row[@"icon"] = [NSData dataWithBytes:png->data() length:png->size()];
    }
    ready(row);
  }));
}

void FinishWebAppInstall(content::WebContents* contents, NSString* name, WebAppInstallDone done) {
  CompleteWebAppInstall(contents, base::SysNSStringToUTF16(name),
                        base::BindOnce(^(std::optional<webapps::AppId> id) {
    done(id ? base::SysUTF8ToNSString(*id) : nil);
  }));
}

NSArray<NSDictionary<NSString*, id>*>* InstalledWebApps(Profile* profile) {
  NSMutableArray* apps = [NSMutableArray array];
  VisitInstalledWebApps(profile, [&](const webapps::AppId& id, std::string_view name, const GURL& start,
                                    const GURL& scope) {
    [apps addObject:@{
      @"id" : base::SysUTF8ToNSString(id),
      @"name" : base::SysUTF8ToNSString(name),
      @"startURL" : base::SysUTF8ToNSString(start.spec()),
      @"scope" : base::SysUTF8ToNSString(scope.spec()),
    }];
  });
  return apps;
}

void UninstallWebApp(Profile* profile, NSString* app_id, void (^done)(BOOL removed)) {
  RemoveInstalledWebApp(profile, base::SysNSStringToUTF8(app_id), base::BindOnce(^(bool removed) {
    done(removed);
  }));
}

bool LaunchWebApp(Profile* profile, NSString* app_id) {
  return OpenInstalledWebApp(profile, base::SysNSStringToUTF8(app_id));
}

}  // namespace cra
