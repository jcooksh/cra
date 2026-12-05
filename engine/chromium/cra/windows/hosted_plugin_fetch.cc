#include "cra/windows/hosted_plugin_fetch.h"

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/memory/raw_ptr_exclusion.h"
#include "base/strings/string_util.h"
#include "base/time/time.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/storage_partition.h"
#include "cra/windows/hosted_web_contents.h"
#include "net/base/isolation_info.h"
#include "net/base/load_flags.h"
#include "net/cookies/site_for_cookies.h"
#include "net/http/http_response_headers.h"
#include "net/http/http_util.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "net/url_request/redirect_info.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/cpp/shared_url_loader_factory.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/mojom/url_response_head.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace {

constexpr size_t kMaxBodyBytes = 4 * 1024 * 1024;
constexpr size_t kMaxHeaderJSONBytes = 64 * 1024;

constexpr net::NetworkTrafficAnnotationTag kTraffic =
    net::DefineNetworkTrafficAnnotation("cra_hosted_plugin_fetch", R"(
      semantics {
        sender: "Cra"
        description: "Reads a live folder or link preview with the selected browser profile's session."
        trigger: "A user opens a link preview or a live folder refreshes."
        data: "The destination URL, request headers, and the selected profile's cookies for the site."
        destination: WEBSITE
      }
      policy {
        cookies_allowed: YES
        cookies_store: "user"
        setting: "Disable the live folder or dismiss the link preview."
        policy_exception_justification: "Not implemented."
      })");

bool ReadHeaders(const uint8_t* json, size_t size,
                 net::HttpRequestHeaders& headers) {
  if (!size) {
    return true;
  }
  if (!json || size > kMaxHeaderJSONBytes) {
    return false;
  }
  auto fields = base::JSONReader::ReadDict(
      std::string_view(reinterpret_cast<const char*>(json), size),
      base::JSON_PARSE_RFC);
  if (!fields) {
    return false;
  }
  for (const auto [name, field] : *fields) {
    const std::string* value = field.GetIfString();
    const std::string key = base::ToLowerASCII(name);
    // Match the original plugin host's restriction on caller-supplied identity
    // and origin headers. The network context supplies credentials itself.
    if (!value || !net::HttpUtil::IsValidHeaderName(name) ||
        !net::HttpUtil::IsValidHeaderValue(*value) || headers.HasHeader(name) ||
        key == "cookie" || key == "authorization" ||
        key == "proxy-authorization" || key == "host" || key == "origin" ||
        key == "referer") {
      return false;
    }
    headers.SetHeader(name, *value);
  }
  return true;
}

int Status(const network::mojom::URLResponseHead* response) {
  return response && response->headers ? response->headers->response_code()
                                       : 0;
}

}  // namespace

struct CraHostedPluginFetch {
  CraHostedPluginFetch(std::unique_ptr<network::SimpleURLLoader> loader,
                       GURL url,
                       void* context,
                       CraHostedPluginFetchReply reply,
                       network::SharedURLLoaderFactory& factory)
      : loader_(std::move(loader)),
        url_(std::move(url)),
        context_(context),
        reply_(reply) {
    loader_->SetAllowHttpErrorResults(true);
    loader_->SetTimeoutDuration(base::Seconds(20));
    loader_->SetOnRedirectCallback(base::BindRepeating(
        &CraHostedPluginFetch::Redirect, base::Unretained(this)));
    loader_->DownloadToString(
        &factory,
        base::BindOnce(&CraHostedPluginFetch::Complete, base::Unretained(this)),
        kMaxBodyBytes);
  }

 private:
  void Redirect(const GURL&,
                const net::RedirectInfo& redirect,
                const network::mojom::URLResponseHead& response,
                std::vector<std::string>*) {
    Reply(Status(&response), redirect.new_url, response.mime_type, {});
  }

  void Complete(std::optional<std::string> body) {
    const auto* response = loader_->ResponseInfo();
    const auto& final_url = loader_->GetFinalURL();
    Reply(body ? Status(response) : 0, final_url.is_valid() ? final_url : url_,
          response ? response->mime_type : std::string(),
          body ? std::move(*body) : std::string());
  }

  void Reply(int status, GURL final_url, std::string mime, std::string body) {
    auto reply = std::exchange(reply_, nullptr);
    // SimpleURLLoader permits destruction in its redirect callback. Destroy
    // it here, before it can follow the redirect with this profile's cookies.
    loader_.reset();
    reply(context_, status, final_url.spec().c_str(), mime.c_str(),
          reinterpret_cast<const uint8_t*>(body.data()), body.size());
  }

  std::unique_ptr<network::SimpleURLLoader> loader_;
  const GURL url_;
  RAW_PTR_EXCLUSION void* const context_;
  CraHostedPluginFetchReply reply_;
};

CraHostedPluginFetch* __cdecl CraStartHostedPluginFetch(
    const wchar_t* folder,
    const char* url,
    const uint8_t* headers,
    size_t headers_size,
    void* context,
    CraHostedPluginFetchReply reply) {
  Profile* profile = cra::GetLoadedHostedProfile(folder);
  if (!profile || !url || !reply) {
    return nullptr;
  }
  GURL target(url);
  if (!target.is_valid() || !target.SchemeIsHTTPOrHTTPS() ||
      !target.has_host() || target.has_username() || target.has_password()) {
    return nullptr;
  }

  auto request = std::make_unique<network::ResourceRequest>();
  if (!ReadHeaders(headers, headers_size, request->headers)) {
    return nullptr;
  }
  request->url = target;
  request->method = "GET";
  const url::Origin origin = url::Origin::Create(target);
  request->site_for_cookies = net::SiteForCookies::FromUrl(target);
  request->request_initiator = origin;
  request->credentials_mode = network::mojom::CredentialsMode::kInclude;
  request->load_flags = net::LOAD_BYPASS_CACHE;
  // Treat the request as first-party in the selected storage partition.
  request->trusted_params.emplace();
  request->trusted_params->isolation_info =
      net::IsolationInfo::CreateForInternalRequest(origin);

  auto factory = profile->GetDefaultStoragePartition()
                     ->GetURLLoaderFactoryForBrowserProcess();
  if (!factory) {
    return nullptr;
  }
  return new CraHostedPluginFetch(
      network::SimpleURLLoader::Create(std::move(request), kTraffic),
      std::move(target), context, reply, *factory);
}

void __cdecl CraReleaseHostedPluginFetch(CraHostedPluginFetch* request) {
  CHECK_CURRENTLY_ON(content::BrowserThread::UI);
  delete request;
}
