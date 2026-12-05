#include "cra/windows/windowless_page_protocol.h"

#include <memory>
#include <string>
#include <string_view>
#include <utility>

#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/values.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"

namespace cra {
namespace {

// The Windows windowless bridge exposes the original PageWatch requests. It
// cannot attach to another target, substitute a network response, or set a
// permission override.
bool Allowed(std::string_view method, const base::DictValue& params) {
  if (method == "Page.enable" || method == "Page.getFrameTree") {
    return params.empty();
  }
  if (method == "Page.handleJavaScriptDialog") {
    return params.size() == 1 && params.FindBool("accept") == false;
  }
  if (method == "Fetch.enable") {
    const auto* patterns = params.FindList("patterns");
    if (params.size() != 1 || !patterns || patterns->size() != 1) {
      return false;
    }
    const auto* pattern = patterns->front().GetIfDict();
    const auto* url = pattern ? pattern->FindString("urlPattern") : nullptr;
    const auto* type = pattern ? pattern->FindString("resourceType") : nullptr;
    return pattern && pattern->size() == 2 && url && *url == "*" && type &&
           *type == "Document";
  }
  if (method == "Fetch.continueRequest" || method == "Fetch.failRequest") {
    const auto* id = params.FindString("requestId");
    if (!id || id->empty()) {
      return false;
    }
    if (method == "Fetch.continueRequest") {
      return params.size() == 1;
    }
    const auto* reason = params.FindString("errorReason");
    return params.size() == 2 && reason && *reason == "BlockedByClient";
  }
  if (method == "Runtime.evaluate") {
    const auto* expression = params.FindString("expression");
    return params.size() == 2 && expression && !expression->empty() &&
           params.FindBool("returnByValue") == true;
  }
  return false;
}

class PageWatchProtocol final : public WindowlessPageProtocol,
                                public content::DevToolsAgentHostClient {
 public:
  PageWatchProtocol(void* context, CraWindowlessPageMessage callback)
      : context_(context), callback_(callback) {}
  ~PageWatchProtocol() override {
    if (auto host = std::move(host_)) {
      host->DetachClient(this);
    }
  }

  bool Connect(content::WebContents& contents) {
    auto host = content::DevToolsAgentHost::GetOrCreateFor(&contents);
    if (!host || !host->AttachClient(this)) {
      return false;
    }
    host_ = std::move(host);
    return true;
  }

  bool Send(int id, const char* method, const char* params, size_t size) override {
    if (!host_ || id <= 0 || !method || !params || size > 65536) {
      return false;
    }
    // SAFETY: The Swift caller lends exactly size bytes for this call.
    auto arguments = base::JSONReader::ReadDict(
        UNSAFE_BUFFERS(std::string_view(params, size)), base::JSON_PARSE_RFC);
    if (!arguments || !Allowed(method, *arguments)) {
      return false;
    }
    base::DictValue command;
    command.Set("id", id);
    command.Set("method", method);
    command.Set("params", std::move(*arguments));
    auto json = base::WriteJson(command);
    if (!json) {
      return false;
    }
    auto host = host_;
    host->DispatchProtocolMessage(this, base::as_byte_span(*json));
    return true;
  }

  void DispatchProtocolMessage(content::DevToolsAgentHost* host,
                               base::span<const uint8_t> message) override {
    if (host_.get() != host) {
      return;
    }
    const auto reply = base::JSONReader::ReadDict(base::as_string_view(message),
                                                 base::JSON_PARSE_RFC);
    if (!reply) {
      return;
    }
    if (!reply->FindInt("id")) {
      const auto* method = reply->FindString("method");
      if (!method || (*method != "Page.javascriptDialogOpening" &&
                      *method != "Fetch.requestPaused")) {
        return;
      }
    }
    const std::string json(base::as_string_view(message));
    callback_(context_.get(), json.c_str());
  }

  void AgentHostClosed(content::DevToolsAgentHost* host) override {
    if (host_.get() == host) {
      host_.reset();
    }
  }

  bool IsTrusted() override { return false; }
  bool MayReadLocalFiles() override { return false; }
  bool MayWriteLocalFiles() override { return false; }
  bool AllowUnsafeOperations() override { return false; }

 private:
  raw_ptr<void> context_;
  CraWindowlessPageMessage callback_;
  scoped_refptr<content::DevToolsAgentHost> host_;
};

}  // namespace

std::unique_ptr<WindowlessPageProtocol> WindowlessPageProtocol::Attach(
    content::WebContents& contents, void* context,
    CraWindowlessPageMessage callback) {
  auto protocol = std::make_unique<PageWatchProtocol>(context, callback);
  return protocol->Connect(contents) ? std::move(protocol) : nullptr;
}

}  // namespace cra
