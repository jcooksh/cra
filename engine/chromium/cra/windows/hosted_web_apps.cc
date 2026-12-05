#include "cra/windows/hosted_web_apps.h"

#include "base/base64.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/strings/utf_string_conversions.h"
#include "base/values.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/web_contents.h"
#include "cra/web_app_registry.h"
#include "cra/windows/hosted_web_contents.h"
#include "url/gurl.h"

void __cdecl CraReadHostedWebAppInstall(CraWindowsPage* page, void* context, CraWebAppRows reply) {
  if (!reply) {
    return;
  }
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  cra::ReadWebAppInstall(contents, base::BindOnce(
      [](void* context, CraWebAppRows reply, std::optional<cra::WebAppInstallPreview> preview) {
        if (!preview) {
          reply(context, nullptr, 0);
          return;
        }
        base::DictValue row;
        row.Set("name", base::UTF16ToUTF8(preview->name));
        row.Set("startURL", preview->start_url);
        row.Set("scope", preview->scope);
        row.Set("hasManifest", preview->has_manifest);
        if (const auto& png = preview->icon_png) {
          row.Set("icon", base::Base64Encode(*png));
        }
        auto json = base::WriteJson(row);
        reply(context, json ? json->data() : nullptr, json ? json->size() : 0);
      }, context, reply));
}

void __cdecl CraCompleteHostedWebAppInstall(CraWindowsPage* page, const wchar_t* name,
                                            void* context, CraWebAppInstalled reply) {
  if (!reply) {
    return;
  }
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  cra::CompleteWebAppInstall(contents, name ? base::WideToUTF16(name) : std::u16string(),
                             base::BindOnce([](void* context, CraWebAppInstalled reply,
                                              std::optional<webapps::AppId> id) {
    reply(context, id ? id->c_str() : nullptr);
  }, context, reply));
}

void __cdecl CraVisitHostedWebApps(const wchar_t* folder, void* context, CraWebAppRows reply) {
  if (!reply) {
    return;
  }
  base::ListValue rows;
  cra::VisitInstalledWebApps(cra::GetLoadedHostedProfile(folder),
                            [&](const webapps::AppId& id, std::string_view name, const GURL& start, const GURL& scope) {
    base::DictValue item;
    item.Set("id", id);
    item.Set("name", name);
    item.Set("startURL", start.spec());
    item.Set("scope", scope.spec());
    rows.Append(std::move(item));
  });
  std::string json = base::WriteJson(rows).value_or("[]");
  reply(context, json.data(), json.size());
}

int __cdecl CraOpenHostedWebApp(const wchar_t* folder, const char* id) {
  return id && cra::OpenInstalledWebApp(cra::GetLoadedHostedProfile(folder), id);
}

void __cdecl CraRemoveHostedWebApp(const wchar_t* folder, const char* id,
                                  void* context, CraWebAppRemoved reply) {
  if (!reply) {
    return;
  }
  if (!id) {
    reply(context, 0);
    return;
  }
  cra::RemoveInstalledWebApp(cra::GetLoadedHostedProfile(folder), id,
                             base::BindOnce([](void* context, CraWebAppRemoved reply, bool removed) {
    reply(context, removed ? 1 : 0);
  }, context, reply));
}

int __cdecl CraSetHostedWebAppLinkHandler(CraWebAppLink handler) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory ||
      (cra::g_navigation_throttles && cra::g_navigation_throttles != &cra::AddInstalledWebAppThrottle)) {
    return 0;
  }
  if (handler) {
    cra::SetWebAppLinkCallback(base::BindRepeating(
        [](CraWebAppLink callback, const GURL& url, const GURL& scope, Profile& profile) {
          const std::string folder = base::WideToUTF8(profile.GetBaseName().value());
          return callback(url.spec().c_str(), scope.spec().c_str(), folder.c_str()) != 0;
        }, handler));
    cra::g_navigation_throttles = &cra::AddInstalledWebAppThrottle;
  } else {
    cra::g_navigation_throttles = nullptr;
    cra::SetWebAppLinkCallback({});
  }
  return 1;
}
