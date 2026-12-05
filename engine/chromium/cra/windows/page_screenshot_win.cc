#include "cra/windows/page_screenshot_win.h"

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "base/check.h"
#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "base/task/single_thread_task_runner.h"
#include "base/threading/platform_thread.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/values.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"

namespace {

constexpr char kScreenshotInFlight = 0;
constexpr int kRequestId = 1;
constexpr auto kScreenshotTimeout = base::Seconds(30);
constexpr char kPageClosed[] =
    R"({"code":-32000,"message":"the page closed during screenshot capture"})";
constexpr char kTimedOut[] =
    R"({"code":-32000,"message":"the screenshot capture timed out"})";
constexpr char kInvalidReply[] =
    R"({"code":-32000,"message":"Chromium returned an invalid screenshot result"})";

std::optional<std::string> ScreenshotCommand(std::string_view text) {
  auto params =
      base::JSONReader::ReadDict(text.empty() ? "{}" : text, base::JSON_PARSE_RFC);
  if (!params) {
    return std::nullopt;
  }
  base::DictValue command;
  command.Set("id", kRequestId);
  command.Set("method", "Page.captureScreenshot");
  command.Set("params", std::move(*params));
  return base::WriteJson(command);
}

}  // namespace

struct CraHostedScreenshotRequest final
    : content::WebContentsObserver,
      content::DevToolsAgentHostClient {
  CraHostedScreenshotRequest(content::WebContents* contents,
                             void* context,
                             CraHostedScreenshotReply callback)
      : content::WebContentsObserver(contents),
        context_(context),
        callback_(callback) {
    contents->SetUserData(&kScreenshotInFlight,
                          std::make_unique<base::SupportsUserData::Data>());
  }

  ~CraHostedScreenshotRequest() override {
    CHECK(owner_ == base::PlatformThread::CurrentRef());
    weak_factory_.InvalidateWeakPtrs();
    waiting_ = false;
    Detach();
  }

  bool Start(std::string command) {
    host_ = content::DevToolsAgentHost::GetOrCreateFor(web_contents());
    scoped_refptr<content::DevToolsAgentHost> host = host_;
    if (!host || !host->AttachClient(this)) {
      host_.reset();
      return false;
    }
    if (!waiting_) {
      return false;
    }
    return base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&CraHostedScreenshotRequest::Send,
                                  weak_factory_.GetWeakPtr(),
                                  std::move(command)));
  }

  void DispatchProtocolMessage(content::DevToolsAgentHost* host,
                               base::span<const uint8_t> message) override {
    if (!waiting_ || host_.get() != host) {
      return;
    }
    const auto reply =
        base::JSONReader::ReadDict(base::as_string_view(message),
                                   base::JSON_PARSE_RFC);
    if (!reply || reply->FindInt("id") != kRequestId) {
      return;
    }
    if (const auto* error = reply->FindDict("error")) {
      Finish({}, base::WriteJson(*error).value_or(kInvalidReply));
      return;
    }
    const auto* result = reply->FindDict("result");
    const auto* data = result ? result->FindString("data") : nullptr;
    if (data && !data->empty()) {
      if (auto json = base::WriteJson(*result)) {
        Finish(std::move(*json), {});
        return;
      }
    }
    Finish({}, kInvalidReply);
  }

  void AgentHostClosed(content::DevToolsAgentHost* host) override {
    if (host_.get() == host) {
      host_.reset();
      Finish({}, kPageClosed);
    }
  }

  void WebContentsDestroyed() override { Finish({}, kPageClosed); }

  bool IsTrusted() override { return false; }
  bool MayReadLocalFiles() override { return false; }
  bool MayWriteLocalFiles() override { return false; }
  bool AllowUnsafeOperations() override { return false; }

 private:
  void Send(std::string command) {
    if (!waiting_ || !host_) {
      return;
    }
    if (!web_contents() ||
        host_ != content::DevToolsAgentHost::GetOrCreateFor(web_contents())) {
      Finish({}, kPageClosed);
      return;
    }
    timer_.Start(
        FROM_HERE, kScreenshotTimeout,
        base::BindOnce(&CraHostedScreenshotRequest::Finish,
                       weak_factory_.GetWeakPtr(), std::string(),
                       std::string(kTimedOut)));
    scoped_refptr<content::DevToolsAgentHost> host = host_;
    host->DispatchProtocolMessage(this, base::as_byte_span(command));
  }

  void Detach() {
    timer_.Stop();
    if (web_contents()) {
      web_contents()->RemoveUserData(&kScreenshotInFlight);
      Observe(nullptr);
    }
    if (auto host = std::move(host_)) {
      host->DetachClient(this);
    }
  }

  void Finish(std::string result, std::string error) {
    if (!std::exchange(waiting_, false)) {
      return;
    }
    timer_.Stop();
    // Chromium can call Finish from inside the agent or WebContents. Detach
    // only after its dispatch stack has returned.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&CraHostedScreenshotRequest::Deliver,
                                  weak_factory_.GetWeakPtr(),
                                  std::move(result), std::move(error)));
  }

  void Deliver(const std::string& result, const std::string& error) {
    Detach();
    auto callback = std::exchange(callback_, nullptr);
    void* context = context_.get();
    context_ = nullptr;
    callback(context, result.empty() ? nullptr : result.c_str(),
             error.empty() ? nullptr : error.c_str());
  }

  const base::PlatformThreadRef owner_ = base::PlatformThread::CurrentRef();
  raw_ptr<void> context_;
  CraHostedScreenshotReply callback_;
  bool waiting_ = true;
  scoped_refptr<content::DevToolsAgentHost> host_;
  base::OneShotTimer timer_;
  base::WeakPtrFactory<CraHostedScreenshotRequest> weak_factory_{this};
};

CraHostedScreenshotRequest* __cdecl CraCaptureHostedScreenshot(
    CraWindowsPage* page,
    const char* params,
    size_t params_size,
    void* context,
    CraHostedScreenshotReply callback) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  constexpr size_t kMaxParamsSize = 16 * 1024;
  if (!contents || contents->IsBeingDestroyed() || !callback ||
      (params_size && !params) || params_size > kMaxParamsSize ||
      contents->GetUserData(&kScreenshotInFlight)) {
    return nullptr;
  }
  // SAFETY: The caller lends at least params_size bytes for this call.
  auto command = ScreenshotCommand(
      params_size ? UNSAFE_BUFFERS(std::string_view(params, params_size))
                  : std::string_view());
  if (!command) {
    return nullptr;
  }
  auto request =
      std::make_unique<CraHostedScreenshotRequest>(contents, context, callback);
  return request->Start(std::move(*command)) ? request.release() : nullptr;
}

void __cdecl CraReleaseHostedScreenshot(CraHostedScreenshotRequest* request) {
  delete request;
}
