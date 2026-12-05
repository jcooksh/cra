#include "cra/windows/hosted_document_start_win.h"

#include <memory>
#include <string>
#include <string_view>
#include <utility>

#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/json/json_writer.h"
#include "base/memory/scoped_refptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_util.h"
#include "base/supports_user_data.h"
#include "base/values.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/web_contents.h"
#include "ui/views/controls/webview/cra_hosted_page.h"

namespace {

const int kDocumentStartClient = 0;
// Transport marker recognized by InspectorInjectedScriptManager. The
// renderer maps it to the real "cra" world only inside an eligible document.
constexpr char kRestrictedWorld[] = "cra:hosted-web-document";

std::string& HostedSource() {
  static base::NoDestructor<std::string> source;
  return *source;
}

class DocumentStartClient final : public base::SupportsUserData::Data,
                                  public content::DevToolsAgentHostClient {
 public:
  DocumentStartClient() = default;
  ~DocumentStartClient() override {
    if (auto host = std::move(host_)) {
      host->DetachClient(this);
    }
  }

  void Install(content::WebContents& contents, std::string_view source) {
    host_ = content::DevToolsAgentHost::GetOrCreateFor(&contents);
    auto host = host_;
    if (!host || !host->AttachClient(this)) {
      host_.reset();
      return;
    }

    base::DictValue params;
    params.Set("source", source);
    params.Set("worldName", kRestrictedWorld);
    params.Set("runImmediately", false);
    base::DictValue command;
    command.Set("id", 2);
    command.Set("method", "Page.addScriptToEvaluateOnNewDocument");
    command.Set("params", std::move(params));
    auto add = base::WriteJson(command);
    if (!add) {
      return;
    }

    // The browser Page handler stores the script in session state, including
    // when Chromium creates a new renderer during navigation. DevTools sends
    // these commands on the frame channel before the first navigation.
    host->DispatchProtocolMessage(
        this, base::as_byte_span(std::string_view(
                  R"({"id":1,"method":"Page.enable"})")));
    if (host_) {
      host->DispatchProtocolMessage(this, base::as_byte_span(*add));
    }
  }

  void DispatchProtocolMessage(content::DevToolsAgentHost*,
                               base::span<const uint8_t>) override {}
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
  scoped_refptr<content::DevToolsAgentHost> host_;
};

}  // namespace

namespace cra {

void InstallHostedDocumentStart(content::WebContents& contents) {
  const auto& source = HostedSource();
  if (source.empty() || !contents.GetUserData(views::CraHostedPageKey()) ||
      contents.GetUserData(&kDocumentStartClient)) {
    return;
  }
  auto client = std::make_unique<DocumentStartClient>();
  client->Install(contents, source);
  contents.SetUserData(&kDocumentStartClient, std::move(client));
}

}  // namespace cra

int __cdecl CraConfigureHostedDocumentStart(const char* source, size_t size) {
  constexpr size_t kMaxScript = 256 * 1024;
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || !source || size == 0 ||
      size > kMaxScript) {
    return 0;
  }
  // SAFETY: The caller lends at least size bytes for the duration of the call.
  const auto text = UNSAFE_BUFFERS(std::string_view(source, size));
  if (!base::IsStringUTF8(text) || text.find('\0') != std::string_view::npos) {
    return 0;
  }
  auto& installed = HostedSource();
  if (!installed.empty()) {
    return installed == text;
  }
  installed = text;
  return 1;
}
