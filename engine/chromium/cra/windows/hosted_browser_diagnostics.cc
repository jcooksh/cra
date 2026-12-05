#include "cra/windows/hosted_browser_diagnostics.h"

#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "base/command_line.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/values.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"

namespace {
constexpr int kRequestId = 1;
constexpr auto kTimeout = base::Seconds(15);
constexpr char kInvalidReply[] =
    R"({"code":-32000,"message":"invalid browser diagnostics result"})";
constexpr char kUnavailable[] =
    R"({"code":-32000,"message":"browser diagnostics target closed"})";
constexpr char kTimedOut[] =
    R"({"code":-32000,"message":"browser diagnostics timed out"})";
}  // namespace

struct CraBrowserDiagnosticRequest final : content::DevToolsAgentHostClient {
  CraBrowserDiagnosticRequest(void* context, CraBrowserDiagnosticReply callback)
      : context_(context), callback_(callback) {}

  ~CraBrowserDiagnosticRequest() override {
    weak_.InvalidateWeakPtrs();
    if (auto host = std::move(host_)) {
      host->DetachClient(this);
    }
  }

  bool Start(const char* method) {
    base::DictValue request;
    request.Set("id", kRequestId);
    request.Set("method", method);
    request.Set("params", base::DictValue());
    auto command = base::WriteJson(request);
    return command && base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                          FROM_HERE,
                          base::BindOnce(&CraBrowserDiagnosticRequest::Send,
                                         weak_.GetWeakPtr(), std::move(*command)));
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
    if (const auto* result = reply->FindDict("result")) {
      if (auto json = base::WriteJson(*result)) {
        Finish(std::move(*json), {});
        return;
      }
    }
    Finish({}, kInvalidReply);
  }

  void AgentHostClosed(content::DevToolsAgentHost* host) override {
    if (host_ && host_.get() == host) {
      host_.reset();
      Finish({}, kUnavailable);
    }
  }

  // A browser target requires a trusted client. The ABI above can only select
  // the two fixed read-only commands and provides no generic dispatcher.
  bool IsTrusted() override { return true; }
  bool MayReadLocalFiles() override { return false; }
  bool MayWriteLocalFiles() override { return false; }
  bool AllowUnsafeOperations() override { return false; }

 private:
  void Send(std::string command) {
    // No tethering task runner or socket factory. This target is connected
    // only to this client and does not start a debugging server.
    auto host = content::DevToolsAgentHost::CreateForBrowser(nullptr, {});
    if (!host || !host->AttachClient(this)) {
      Finish({}, kUnavailable);
      return;
    }
    host_ = host;
    timer_.Start(FROM_HERE, kTimeout,
                 base::BindOnce(&CraBrowserDiagnosticRequest::Finish,
                                weak_.GetWeakPtr(), std::string(),
                                std::string(kTimedOut)));
    host->DispatchProtocolMessage(this, base::as_byte_span(command));
  }

  void Finish(std::string result, std::string error) {
    if (!std::exchange(waiting_, false)) {
      return;
    }
    timer_.Stop();
    // Leave the DevTools dispatch stack before the caller can detach or
    // release the request in its reply handler.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&CraBrowserDiagnosticRequest::Deliver, weak_.GetWeakPtr(),
                       std::move(result), std::move(error)));
  }

  void Deliver(const std::string& result, const std::string& error) {
    callback_(context_.get(), result.empty() ? nullptr : result.c_str(),
              error.empty() ? nullptr : error.c_str());
  }

  raw_ptr<void> context_;
  CraBrowserDiagnosticReply callback_;
  bool waiting_ = true;
  scoped_refptr<content::DevToolsAgentHost> host_;
  base::OneShotTimer timer_;
  base::WeakPtrFactory<CraBrowserDiagnosticRequest> weak_{this};
};

CraBrowserDiagnosticRequest* __cdecl CraRequestHostedBrowserDiagnostic(
    int diagnostic,
    void* context,
    CraBrowserDiagnosticReply callback) {
  if (!callback || !content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !base::CommandLine::ForCurrentProcess()->HasSwitch("cra-hosted-browser")) {
    return nullptr;
  }
  const char* method;
  switch (diagnostic) {
    case CraBrowserVersion:
      method = "Browser.getVersion";
      break;
    case CraBrowserSystemInfo:
      method = "SystemInfo.getInfo";
      break;
    default:
      return nullptr;
  }
  auto request = std::make_unique<CraBrowserDiagnosticRequest>(context, callback);
  return request->Start(method) ? request.release() : nullptr;
}

void __cdecl CraReleaseHostedBrowserDiagnostic(
    CraBrowserDiagnosticRequest* request) {
  delete request;
}
