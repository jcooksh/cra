#include "cra/windows/page_evaluation_win.h"

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/values.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/common/url_constants.h"
#include "cra/windows/hosted_web_contents.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace {

constexpr char kWorld[] = "cra";
constexpr auto kRequestTimeout = base::Seconds(30);
constexpr char kRetired[] =
    R"({"code":-32000,"message":"the page evaluation was retired"})";
constexpr char kTimeout[] =
    R"({"code":-32000,"message":"the page evaluation timed out"})";
constexpr char kInvalidReply[] =
    R"({"code":-32000,"message":"Chromium returned an invalid evaluation result"})";

std::optional<base::DictValue> ReadParameters(std::string_view json) {
  auto params = base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
  if (!params || !params->FindString("expression")) {
    return std::nullopt;
  }
  for (const auto [key, value] : *params) {
    if (key == "expression" || (key == "awaitPromise" && value.is_bool()) ||
        (key == "returnByValue" && value.is_bool() && value.GetBool()) ||
        (key == "userGesture" && value.is_bool() && !value.GetBool())) {
      continue;
    }
    if (key == "timeout" && value.is_double() &&
        value.GetDouble() > 0 && value.GetDouble() <= 10000) {
      continue;
    }
    if (key == "timeout" && value.is_int() &&
        value.GetInt() > 0 && value.GetInt() <= 10000) {
      continue;
    }
    return std::nullopt;
  }
  params->Set("returnByValue", true);
  params->Set("allowUnsafeEvalBlockedByCSP", false);
  if (!params->contains("timeout")) {
    params->Set("timeout", 5000);
  }
  return params;
}

}  // namespace

struct CraHostedEvaluationRequest final : content::WebContentsObserver,
                                          content::DevToolsAgentHostClient {
  CraHostedEvaluationRequest(content::WebContents* contents,
                             content::RenderFrameHost& frame,
                             base::DictValue params,
                             void* context,
                             CraHostedEvaluationCurrent current,
                             CraHostedEvaluationReply reply)
      : content::WebContentsObserver(contents),
        document_(frame.GetWeakDocumentPtr()),
        frame_id_(frame.GetDevToolsFrameToken().ToString()),
        params_(std::move(params)),
        context_(context),
        current_(current),
        reply_(reply) {}

  ~CraHostedEvaluationRequest() override {
    weak_.InvalidateWeakPtrs();
    waiting_ = false;
    Detach();
  }

  bool Start() {
    host_ = content::DevToolsAgentHost::GetOrCreateFor(web_contents());
    if (!host_ || !host_->AttachClient(this)) {
      host_.reset();
      return false;
    }
    return Post(Stage::kEnable);
  }

  bool IsTrusted() override { return false; }
  bool MayReadLocalFiles() override { return false; }
  bool MayWriteLocalFiles() override { return false; }
  bool AllowUnsafeOperations() override { return false; }
  bool MayAttachToURL(const GURL& url, bool is_webui) override {
    return !is_webui && url.SchemeIsHTTPOrHTTPS();
  }

  void DidStartNavigation(content::NavigationHandle* navigation) override {
    if (navigation->IsInPrimaryMainFrame()) {
      navigation_changed_ = true;
      Finish({}, kRetired);
    }
  }

  void WebContentsDestroyed() override { Finish({}, kRetired); }

  void AgentHostClosed(content::DevToolsAgentHost* host) override {
    if (host_.get() == host) {
      host_.reset();
      Finish({}, kRetired);
    }
  }

  void DispatchProtocolMessage(content::DevToolsAgentHost* host,
                               base::span<const uint8_t> message) override {
    constexpr size_t kMaxReply = 2 * 1024 * 1024;
    if (!waiting_ || host != host_.get() || message.size() > kMaxReply) {
      return;
    }
    const auto json = base::JSONReader::ReadDict(
        base::as_string_view(message), base::JSON_PARSE_RFC);
    if (!json) {
      return;
    }
    if (stage_ != Stage::kEvaluate) {
      RecordContext(*json);
    }
    if (json->FindInt("id") != static_cast<int>(stage_)) {
      return;
    }
    if (const auto* error = json->FindDict("error")) {
      Finish({}, base::WriteJson(*error).value_or(kInvalidReply));
      return;
    }
    const auto* result = json->FindDict("result");
    if (!result) {
      Finish({}, kInvalidReply);
      return;
    }
    switch (stage_) {
      case Stage::kEnable:
        if (!Post(Stage::kWorld)) {
          Finish({}, kRetired);
        }
        return;
      case Stage::kWorld:
        if (!context_id_ ||
            result->FindInt("executionContextId") != context_id_ ||
            !Post(Stage::kEvaluate)) {
          Finish({}, kInvalidReply);
        }
        return;
      case Stage::kEvaluate:
        if (!result->FindDict("result")) {
          Finish({}, kInvalidReply);
        } else if (auto answer = base::WriteJson(*result)) {
          Finish(std::move(*answer), {});
        } else {
          Finish({}, kInvalidReply);
        }
        return;
    }
  }

 private:
  enum class Stage { kEnable = 1, kWorld, kEvaluate };

  bool IsCurrentDocument() const {
    auto* frame = document_.AsRenderFrameHostIfValid();
    return !navigation_changed_ && web_contents() &&
           !web_contents()->IsBeingDestroyed() && frame &&
           frame == web_contents()->GetPrimaryMainFrame() &&
           frame->IsRenderFrameLive() &&
           !frame->GetLastCommittedOrigin().opaque();
  }

  void RecordContext(const base::DictValue& json) {
    const auto* method = json.FindString("method");
    if (!method || *method != "Runtime.executionContextCreated") {
      return;
    }
    const auto* parameters = json.FindDict("params");
    const auto* context = parameters ? parameters->FindDict("context") : nullptr;
    const auto* data = context ? context->FindDict("auxData") : nullptr;
    if (!context || !data || !data->FindString("frameId") ||
        *data->FindString("frameId") != frame_id_ ||
        data->FindBool("isDefault") != false || !context->FindString("name") ||
        *context->FindString("name") != kWorld) {
      return;
    }
    const auto* unique = context->FindString("uniqueId");
    if (auto id = context->FindInt("id"); id && unique && !unique->empty()) {
      context_id_ = *id;
      unique_context_id_ = *unique;
    }
  }

  bool Post(Stage stage) {
    return base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&CraHostedEvaluationRequest::Send,
                                  weak_.GetWeakPtr(), stage));
  }

  void Send(Stage stage) {
    if (!waiting_) {
      return;
    }
    auto self = weak_.GetWeakPtr();
    const bool current = IsCurrentDocument() && current_(context_);
    if (!self || !waiting_) {
      return;
    }
    if (!current || !IsCurrentDocument() || !host_) {
      Finish({}, kRetired);
      return;
    }

    stage_ = stage;
    base::DictValue command;
    command.Set("id", static_cast<int>(stage));
    switch (stage) {
      case Stage::kEnable:
        command.Set("method", "Runtime.enable");
        timer_.Start(
            FROM_HERE, kRequestTimeout,
            base::BindOnce(&CraHostedEvaluationRequest::Finish,
                           weak_.GetWeakPtr(), std::string(),
                           std::string(kTimeout)));
        break;
      case Stage::kWorld: {
        command.Set("method", "Page.createIsolatedWorld");
        base::DictValue world;
        world.Set("frameId", frame_id_);
        world.Set("worldName", kWorld);
        command.Set("params", std::move(world));
        break;
      }
      case Stage::kEvaluate:
        command.Set("method", "Runtime.evaluate");
        // Process-local context IDs may be reused after a navigation.
        params_.Set("uniqueContextId", unique_context_id_);
        command.Set("params", std::move(params_));
        break;
    }
    auto request = base::WriteJson(command);
    if (!request) {
      Finish({}, kInvalidReply);
      return;
    }
    auto host = host_;
    host->DispatchProtocolMessage(this, base::as_byte_span(*request));
  }

  void Finish(std::string result, std::string error) {
    if (!std::exchange(waiting_, false)) {
      return;
    }
    timer_.Stop();
    // Detach after the current renderer/observer callback has unwound.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&CraHostedEvaluationRequest::Deliver,
                                  weak_.GetWeakPtr(), std::move(result),
                                  std::move(error)));
  }

  void Deliver(std::string result, std::string error) {
    if (!result.empty() && !IsCurrentDocument()) {
      result.clear();
      error = kRetired;
    }
    Detach();
    auto reply = std::exchange(reply_, nullptr);
    void* context = context_.get();
    context_ = nullptr;
    reply(context, result.empty() ? nullptr : result.c_str(),
          error.empty() ? nullptr : error.c_str());
  }

  void Detach() {
    timer_.Stop();
    Observe(nullptr);
    if (auto host = std::move(host_)) {
      host->DetachClient(this);
    }
  }

  const content::WeakDocumentPtr document_;
  const std::string frame_id_;
  base::DictValue params_;
  raw_ptr<void> context_;
  const CraHostedEvaluationCurrent current_;
  CraHostedEvaluationReply reply_;
  bool waiting_ = true;
  bool navigation_changed_ = false;
  Stage stage_ = Stage::kEnable;
  std::optional<int> context_id_;
  std::string unique_context_id_;
  scoped_refptr<content::DevToolsAgentHost> host_;
  base::OneShotTimer timer_;
  base::WeakPtrFactory<CraHostedEvaluationRequest> weak_{this};
};

int __cdecl CraExecuteHostedPageJavaScript(CraWindowsPage* page,
                                           const char* script,
                                           size_t script_size,
                                           int in_devtools) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || !script || !script_size) {
    return 0;
  }
  if (in_devtools) {
    auto* window = DevToolsWindow::GetInstanceForInspectedWebContents(contents);
    contents = window ? window->GetDevToolsWebContents().get() : nullptr;
    if (!contents || contents->IsBeingDestroyed() ||
        !contents->GetLastCommittedURL().SchemeIs(content::kChromeDevToolsScheme)) {
      return 0;
    }
  }
  auto* frame = contents->GetPrimaryMainFrame();
  if (!frame || !frame->IsActive() || !frame->IsRenderFrameLive() ||
      contents->GetController().GetPendingEntry()) {
    return 0;
  }
  std::u16string source;
  if (!base::UTF8ToUTF16(script, script_size, &source)) {
    return 0;
  }

  // As on Mac, dispatch to the current main frame's global world without
  // minting user activation. Keep this separate from isolated evaluation.
  frame->ExecuteJavaScriptForTests(source, base::NullCallback(), /*world_id=*/0);
  return 1;
}

CraHostedEvaluationRequest* __cdecl CraEvaluateHostedPage(
    CraWindowsPage* page,
    const char* params,
    size_t params_size,
    void* context,
    CraHostedEvaluationCurrent current,
    CraHostedEvaluationReply reply) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  constexpr size_t kMaxParams = 256 * 1024;
  if (!contents || contents->IsBeingDestroyed() || !params || !params_size ||
      params_size > kMaxParams || !current || !reply) {
    return nullptr;
  }
  auto* frame = contents->GetPrimaryMainFrame();
  if (!frame || !frame->IsRenderFrameLive() ||
      !frame->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      frame->GetLastCommittedOrigin().opaque()) {
    return nullptr;
  }
  // SAFETY: The caller lends at least params_size bytes for this call.
  auto parsed = ReadParameters(UNSAFE_BUFFERS(std::string_view(params, params_size)));
  if (!parsed) {
    return nullptr;
  }
  auto request = std::make_unique<CraHostedEvaluationRequest>(
      contents, *frame, std::move(*parsed), context, current, reply);
  return request->Start() ? request.release() : nullptr;
}

void __cdecl CraReleaseHostedEvaluation(CraHostedEvaluationRequest* request) {
  delete request;
}
