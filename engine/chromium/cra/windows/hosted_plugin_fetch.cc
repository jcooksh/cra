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
#include "services/network/public/cpp/simple_url_loader_stream_consumer.h"
#include "services/network/public/mojom/url_response_head.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace {

constexpr size_t kMaxPluginBodyBytes = 4 * 1024 * 1024;
constexpr size_t kMaxPreviewBodyBytes = 64 * 1024 * 1024;

enum class FetchMode { kPlugin, kPreview };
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

bool IsHTTPDestination(const GURL& url) {
  return url.is_valid() && url.SchemeIsHTTPOrHTTPS() && url.has_host() &&
         !url.has_username() && !url.has_password();
}

int Status(const network::mojom::URLResponseHead* response) {
  return response && response->headers ? response->headers->response_code()
                                       : 0;
}

}  // namespace

struct CraHostedPluginFetch final : network::SimpleURLLoaderStreamConsumer {
  CraHostedPluginFetch(std::unique_ptr<network::SimpleURLLoader> loader,
                       GURL url,
                       void* context,
                       CraHostedPluginFetchReply reply,
                       network::SharedURLLoaderFactory& factory,
                       FetchMode mode,
                       std::vector<std::string> header_names)
      : loader_(std::move(loader)),
        url_(std::move(url)),
        context_(context),
        reply_(reply),
        mode_(mode),
        header_names_(std::move(header_names)) {
    loader_->SetAllowHttpErrorResults(true);
    loader_->SetTimeoutDuration(base::Seconds(20));
    loader_->SetOnRedirectCallback(base::BindRepeating(
        &CraHostedPluginFetch::Redirect, base::Unretained(this)));
    if (mode == FetchMode::kPlugin) {
      loader_->DownloadToString(
          &factory,
          base::BindOnce(&CraHostedPluginFetch::Complete, base::Unretained(this)),
          kMaxPluginBodyBytes);
    } else {
      // Chromium's DownloadToString caps bounded downloads at 5 MiB. Use
      // the streaming API to enforce the original previews' 64 MiB limit.
      loader_->DownloadAsStream(&factory, this);
    }
  }

 private:
  void Redirect(const GURL& previous,
                const net::RedirectInfo& redirect,
                const network::mojom::URLResponseHead& response,
                std::vector<std::string>* removed_headers) {
    if (mode_ == FetchMode::kPlugin) {
      Reply(Status(&response), redirect.new_url, response.mime_type, {});
    } else if (!IsHTTPDestination(redirect.new_url)) {
      Reply(0, url_, {}, {});
    } else if (!url::Origin::Create(previous).IsSameOriginWith(redirect.new_url)) {
      // The profile's network context computes cookies for the redirected
      // destination. Never forward caller-provided headers to another origin.
      removed_headers->insert(removed_headers->end(), header_names_.begin(),
                              header_names_.end());
      header_names_.clear();
    }
  }

  void OnDataReceived(std::string_view bytes, base::OnceClosure resume) override {
    if (bytes.size() > kMaxPreviewBodyBytes - body_.size()) {
      // This aborts an active stream. Completion-only loader getters are
      // unavailable until Chromium has finished the request.
      Reply(0, url_, {}, {});
      return;
    }
    body_.append(bytes);
    std::move(resume).Run();
  }

  void OnComplete(bool success) override {
    Complete(success ? std::make_optional(std::move(body_)) : std::nullopt);
  }

  void OnRetry(base::OnceClosure start_retry) override {
    body_.clear();
    std::move(start_retry).Run();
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
    // it here when returning a manual redirect or refusing a destination.
    loader_.reset();
    reply(context_, status, final_url.spec().c_str(), mime.c_str(),
          reinterpret_cast<const uint8_t*>(body.data()), body.size());
  }

  std::unique_ptr<network::SimpleURLLoader> loader_;
  const GURL url_;
  RAW_PTR_EXCLUSION void* const context_;
  CraHostedPluginFetchReply reply_;
  const FetchMode mode_;
  std::vector<std::string> header_names_;
  std::string body_;
};

namespace {

CraHostedPluginFetch* StartHostedFetch(
    const wchar_t* folder,
    const char* url,
    const uint8_t* headers,
    size_t headers_size,
    void* context,
    CraHostedPluginFetchReply reply,
    FetchMode mode) {
  Profile* profile = cra::GetLoadedHostedProfile(folder);
  if (!profile || !url || !reply) {
    return nullptr;
  }
  GURL target(url);
  if (!IsHTTPDestination(target)) {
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
  std::vector<std::string> header_names;
  if (mode == FetchMode::kPreview) {
    request->do_not_prompt_for_login = true;
    for (const auto& header : request->headers.GetHeaderVector()) {
      header_names.push_back(header.key);
    }
  }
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
      std::move(target), context, reply, *factory, mode, std::move(header_names));
}

}  // namespace

CraHostedPluginFetch* __cdecl CraStartHostedPluginFetch(
    const wchar_t* folder, const char* url, const uint8_t* headers,
    size_t headers_size, void* context, CraHostedPluginFetchReply reply) {
  return StartHostedFetch(folder, url, headers, headers_size, context, reply,
                          FetchMode::kPlugin);
}

CraHostedPluginFetch* __cdecl CraStartHostedPreviewFetch(
    const wchar_t* folder, const char* url, const uint8_t* headers,
    size_t headers_size, void* context, CraHostedPluginFetchReply reply) {
  return StartHostedFetch(folder, url, headers, headers_size, context, reply,
                          FetchMode::kPreview);
}

void __cdecl CraReleaseHostedPluginFetch(CraHostedPluginFetch* request) {
  CHECK_CURRENTLY_ON(content::BrowserThread::UI);
  delete request;
}
