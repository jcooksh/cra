#include <windows.h>
#include "CraCefBootstrap.h"

#include "include/cef_app.h"
#include "include/cef_command_line.h"
#include "include/cef_parser.h"
#include "include/cef_request_context.h"
#include "include/cef_sandbox_win.h"
#include "include/cef_task.h"
#include "include/cef_urlrequest.h"
#include "include/cef_version_info.h"

#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <utility>

namespace {
constexpr size_t bodyLimit = 4 * 1024 * 1024;

std::string engineVersion() {
    std::string result;
    for (int part = 4; part < 8; ++part) {
        if (part != 4) result += '.';
        result += std::to_string(cef_version_info(part));
    }
    return result;
}

struct Reply {
    int status = 0;
    CefString url, location, mime;
    std::string body;
};

bool writeReply(const std::filesystem::path &path, const Reply &reply) {
    auto json = CefDictionaryValue::Create();
    json->SetInt("status", reply.status);
    json->SetString("url", reply.url);
    json->SetString("location", reply.location);
    json->SetString("mime", reply.mime);
    json->SetString("body", reply.body);
    json->SetString("engine", engineVersion());
    auto value = CefValue::Create();
    value->SetDictionary(json);
    const auto bytes = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
    std::ofstream output(path, std::ios::binary);
    output.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
    return output.good();
}

class FetchClient final : public CefURLRequestClient {
public:
    explicit FetchClient(std::function<void(Reply)> completion) : completion_(std::move(completion)) {}

    void OnRequestComplete(CefRefPtr<CefURLRequest> request) override {
        Reply reply;
        const auto response = request->GetResponse();
        reply.url = request->GetRequest()->GetURL();
        if (response) {
            const int code = response->GetStatus();
            const bool redirect = code >= 300 && code < 400;
            if (!tooLarge_ && (request->GetRequestStatus() == UR_SUCCESS || redirect)) {
                reply.status = code;
                if (!response->GetURL().empty()) reply.url = response->GetURL();
                reply.mime = response->GetMimeType();
                if (redirect) reply.location = response->GetHeaderByName("Location");
                else reply.body = std::move(body_);
            }
        }
        completion_(std::move(reply));
    }

    void OnUploadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}
    void OnDownloadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}

    void OnDownloadData(CefRefPtr<CefURLRequest> request, const void *data, size_t length) override {
        if (length > bodyLimit - body_.size()) {
            tooLarge_ = true;
            request->Cancel();
            return;
        }
        body_.append(static_cast<const char *>(data), length);
    }

    bool GetAuthCredentials(bool, const CefString &, int, const CefString &, const CefString &,
                            CefRefPtr<CefAuthCallback>) override { return false; }

private:
    std::function<void(Reply)> completion_;
    std::string body_;
    bool tooLarge_ = false;
    IMPLEMENT_REFCOUNTING(FetchClient);
};

class Deadline final : public CefTask {
public:
    explicit Deadline(std::function<void()> action) : action_(std::move(action)) {}
    void Execute() override { action_(); }

private:
    std::function<void()> action_;
    IMPLEMENT_REFCOUNTING(Deadline);
};

class FetchApp final : public CefApp, public CefBrowserProcessHandler {
public:
    FetchApp(std::filesystem::path input, std::filesystem::path output, bool localFixture)
        : input_(std::move(input)), output_(std::move(output)), localFixture_(localFixture) {}

    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }

    void OnBeforeCommandLineProcessing(const CefString &process, CefRefPtr<CefCommandLine> command) override {
        if (process.empty() && localFixture_) {
            command->AppendSwitchWithValue("host-resolver-rules", "MAP cra-cef-fixture.test 127.0.0.1");
            command->AppendSwitch("no-proxy-server");
            command->AppendSwitch("disable-background-networking");
        }
    }

    void OnContextInitialized() override {
        std::ifstream input(input_, std::ios::binary);
        std::string json(64 * 1024, '\0');
        input.read(json.data(), json.size());
        const auto length = static_cast<size_t>(input.gcount());
        if (!input.eof() || !length) return finish({});
        const auto value = CefParseJSON(json.data(), length, JSON_PARSER_RFC);
        if (!value || value->GetType() != VTYPE_DICTIONARY) return finish({});
        const auto config = value->GetDictionary();
        const auto address = config->GetString("url");
        CefURLParts parts;
        if (!CefParseURL(address, parts)) return finish({});
        const CefString scheme(&parts.scheme);
        if (scheme != "http" && scheme != "https") return finish({});

        const auto request = CefRequest::Create();
        request->SetURL(address);
        request->SetMethod("GET");
        request->SetFlags(UR_FLAG_ALLOW_STORED_CREDENTIALS | UR_FLAG_SKIP_CACHE | UR_FLAG_STOP_ON_REDIRECT);
        request->SetFirstPartyForCookies(address);
        if (const auto headers = config->GetDictionary("headers")) {
            CefDictionaryValue::KeyList keys;
            headers->GetKeys(keys);
            CefRequest::HeaderMap fields;
            for (const auto &key : keys) fields.emplace(key, headers->GetString(key));
            request->SetHeaderMap(fields);
        }

        pending_ = CefURLRequest::Create(request, new FetchClient([this](Reply reply) { finish(std::move(reply)); }),
                                         CefRequestContext::GetGlobalContext());
        if (!pending_) return finish({});
        CefPostDelayedTask(TID_UI, new Deadline([this] {
            if (!finished_ && pending_) pending_->Cancel();
        }), 20000);
    }

    bool wroteReply() const { return wroteReply_; }

private:
    void finish(Reply reply) {
        if (finished_) return;
        finished_ = true;
        wroteReply_ = writeReply(output_, reply);
        pending_ = nullptr;
        CefQuitMessageLoop();
    }

    const std::filesystem::path input_;
    const std::filesystem::path output_;
    const bool localFixture_;
    CefRefPtr<CefURLRequest> pending_;
    bool finished_ = false;
    bool wroteReply_ = false;
    IMPLEMENT_REFCOUNTING(FetchApp);
};
} // namespace

CEF_BOOTSTRAP_EXPORT int RunConsoleMain(int, char **, void *sandboxInfo, cef_version_info_t *) {
    if (!sandboxInfo || craHasNoSandboxSwitch()) return 10;
    const CefMainArgs arguments(GetModuleHandleW(nullptr));
    const int childResult = CefExecuteProcess(arguments, nullptr, sandboxInfo);
    if (childResult >= 0) return childResult;
    if (engineVersion() != "156.0.8078.96") return 11;

    const auto command = CefCommandLine::CreateCommandLine();
    command->InitFromString(GetCommandLineW());
    const std::filesystem::path input(command->GetSwitchValue("cra-request").ToWString());
    const std::filesystem::path output(command->GetSwitchValue("cra-response").ToWString());
    const std::filesystem::path cache(command->GetSwitchValue("cra-cache").ToWString());
    if (input.empty() || output.empty() || cache.empty()) return 12;

    CefSettings settings;
    settings.no_sandbox = false;
    CefString(&settings.root_cache_path).FromWString(cache.native());
    CefString(&settings.cache_path).FromWString(cache.native());
    settings.persist_session_cookies = true;

    CefRefPtr<FetchApp> app(new FetchApp(input, output, command->HasSwitch("cra-local-fixture")));
    if (!CefInitialize(arguments, settings, app, sandboxInfo)) return 13;
    CefRunMessageLoop();
    CefShutdown();
    return app->wroteReply() ? 0 : 14;
}
