#include <windows.h>
#include "CraCefBootstrap.h"
#include "../Transport/include/CraCefTransport.h"

#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_parser.h"
#include "include/cef_render_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/cef_sandbox_win.h"
#include "include/cef_task.h"
#include "include/cef_version_info.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {
using Path = std::filesystem::path;
using Clock = std::chrono::steady_clock;

Path temporaryPath(Path path) {
    path += L".tmp";
    return path;
}

void publish(const Path &temporary, const Path &destination) {
    MoveFileExW(temporary.c_str(), destination.c_str(), MOVEFILE_REPLACE_EXISTING);
}

void writeJSON(const Path &path, CefRefPtr<CefDictionaryValue> json) {
    auto value = CefValue::Create();
    value->SetDictionary(json);
    const auto text = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
    const auto temporary = temporaryPath(path);
    std::ofstream file(temporary, std::ios::binary);
    file.write(text.data(), static_cast<std::streamsize>(text.size()));
    file.close();
    if (file.good()) publish(temporary, path);
}

CefRefPtr<CefDictionaryValue> readJSON(const Path &path) {
    std::string text(16 * 1024, '\0');
    std::ifstream file(path, std::ios::binary);
    file.read(text.data(), text.size());
    if (!file.eof() || !file.gcount()) return nullptr;
    const auto value = CefParseJSON(text.data(), static_cast<size_t>(file.gcount()), JSON_PARSER_RFC);
    return value && value->GetType() == VTYPE_DICTIONARY ? value->GetDictionary() : nullptr;
}

std::string engineVersion() {
    std::string result;
    for (int part = 4; part < 8; ++part) {
        if (part != 4) result += '.';
        result += std::to_string(cef_version_info(part));
    }
    return result;
}

class PageClient final : public CefClient, public CefLifeSpanHandler, public CefDisplayHandler,
                         public CefLoadHandler, public CefRenderHandler, public CefRequestHandler,
                         public CefResourceRequestHandler {
public:
    using FrameWriter = std::unique_ptr<CraCefFrame, decltype(&craCefFrameRelease)>;

    PageClient(Path directory, CefString port, FrameWriter frame)
        : directory_(std::move(directory)), port_(std::move(port)), frame_(std::move(frame)) {}

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefRenderHandler> GetRenderHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        browser_ = browser;
        browser->GetHost()->WasHidden(true);
        auto state = event("created");
        state->SetString("value", engineVersion());
        emit(state);
        schedule();
    }

    void OnBeforeClose(CefRefPtr<CefBrowser>) override {
        browser_ = nullptr;
        emit(event("closed"));
        CefQuitMessageLoop();
    }

    bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString &, const CefString &,
                       CefLifeSpanHandler::WindowOpenDisposition, bool, const CefPopupFeatures &, CefWindowInfo &,
                       CefRefPtr<CefClient> &, CefBrowserSettings &, CefRefPtr<CefDictionaryValue> &, bool *) override {
        return true;
    }

    bool OnBeforeBrowse(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                        bool, bool redirect) override {
        const auto url = request->GetURL();
        if (!allowed(url)) return true;
        if (frame->IsMain() && url != "about:blank") {
            auto state = event("navigate");
            state->SetString("value", url);
            state->SetBool("first", !redirect);
            emit(state);
        }
        return false;
    }

    CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
        CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>, bool, bool,
        const CefString &, bool &) override { return this; }

    ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>,
                                     CefRefPtr<CefRequest> request, CefRefPtr<CefCallback>) override {
        return allowed(request->GetURL()) ? RV_CONTINUE : RV_CANCEL;
    }

    void OnResourceRedirect(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, CefRefPtr<CefRequest>,
                            CefRefPtr<CefResponse>, CefString &destination) override {
        if (!allowed(destination)) destination = "about:blank";
    }

    void OnAddressChange(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, const CefString &url) override {
        if (frame->IsMain() && url != "about:blank") emitValue("url", url);
    }

    void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString &title) override {
        if (browser->GetMainFrame()->GetURL() != "about:blank") emitValue("title", title);
    }

    void OnLoadingStateChange(CefRefPtr<CefBrowser>, bool loading, bool back, bool forward) override {
        auto state = event("loading");
        state->SetBool("loading", loading);
        state->SetBool("back", back);
        state->SetBool("forward", forward);
        emit(state);
    }

    void OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) override {
        if (frame->IsMain() && frame->GetURL() != "about:blank") emitValue("commit", frame->GetURL());
    }

    void OnLoadEnd(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, int status) override {
        if (!frame->IsMain() || frame->GetURL() == "about:blank") return;
        auto state = event("finish");
        state->SetString("value", frame->GetURL());
        state->SetInt("status", status);
        emit(state);
    }

    void OnLoadError(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, ErrorCode error,
                     const CefString &, const CefString &url) override {
        if (!frame->IsMain()) return;
        auto state = event("error");
        state->SetString("value", url);
        state->SetInt("status", error);
        emit(state);
    }

    void GetViewRect(CefRefPtr<CefBrowser>, CefRect &rect) override { rect = CefRect(0, 0, width_, height_); }

    void OnPaint(CefRefPtr<CefBrowser> browser, PaintElementType type, const RectList &, const void *pixels,
                 int width, int height) override {
        if (!visible_ || type != PET_VIEW || !pixels || width < 1 || height < 1 ||
            width > CraCefFrameMaxWidth || height > CraCefFrameMaxHeight) return;
        if (!craCefFrameWrite(frame_.get(), pixels, width, height)) browser->GetHost()->Invalidate(PET_VIEW);
    }

private:
    bool allowed(const CefString &address) const {
        if (address == "about:blank") return true;
        CefURLParts parts;
        return CefParseURL(address, parts) && CefString(&parts.scheme) == "http" &&
            CefString(&parts.host) == "cra-cef-fixture.test" && CefString(&parts.port) == port_ &&
            CefString(&parts.username).empty() && CefString(&parts.password).empty();
    }

    static CefRefPtr<CefDictionaryValue> event(const char *kind) {
        auto state = CefDictionaryValue::Create();
        state->SetString("kind", kind);
        return state;
    }

    void emit(CefRefPtr<CefDictionaryValue> state) {
        const auto number = std::to_wstring(++sequence_);
        writeJSON(directory_ / L"events" / (std::wstring(12 - number.size(), L'0') + number + L".json"), state);
    }

    void emitValue(const char *kind, const CefString &value) {
        auto state = event(kind);
        state->SetString("value", value);
        emit(state);
    }

    void schedule();

    void tick() {
        if (!browser_ || closing_) return;
        if (Clock::now() - started_ > std::chrono::seconds(55)) {
            closing_ = true;
            browser_->GetHost()->CloseBrowser(true);
            return;
        }
        std::vector<Path> commands;
        std::error_code error;
        for (std::filesystem::directory_iterator cursor(directory_ / L"commands", error), end;
             !error && cursor != end; cursor.increment(error)) {
            if (cursor->path().extension() == L".json") commands.push_back(cursor->path());
        }
        std::sort(commands.begin(), commands.end());
        for (const auto &source : commands) {
            const auto command = readJSON(source);
            std::filesystem::remove(source, error);
            if (!command) continue;
            const auto kind = command->GetString("kind");
            if (kind == "load") {
                const auto url = command->GetString("url");
                if (allowed(url)) browser_->GetMainFrame()->LoadURL(url);
            } else if (kind == "size") {
                width_ = std::clamp(command->GetInt("width"), 1, static_cast<int>(CraCefFrameMaxWidth));
                height_ = std::clamp(command->GetInt("height"), 1, static_cast<int>(CraCefFrameMaxHeight));
                const bool show = command->GetBool("visible");
                if (show != visible_) browser_->GetHost()->WasHidden(!show);
                visible_ = show;
                if (visible_) browser_->GetHost()->WasResized();
            } else if (kind == "back") {
                if (browser_->CanGoBack()) browser_->GoBack();
            } else if (kind == "forward") {
                if (browser_->CanGoForward()) browser_->GoForward();
            } else if (kind == "reload") {
                browser_->Reload();
            } else if (kind == "reloadIgnoringCache") {
                browser_->ReloadIgnoreCache();
            } else if (kind == "stop") {
                browser_->StopLoad();
            } else if (kind == "close") {
                closing_ = true;
                browser_->GetHost()->CloseBrowser(true);
                return;
            }
        }
        schedule();
    }

    class Poll final : public CefTask {
    public:
        explicit Poll(CefRefPtr<PageClient> client) : client_(std::move(client)) {}
        void Execute() override { client_->tick(); }
    private:
        const CefRefPtr<PageClient> client_;
        IMPLEMENT_REFCOUNTING(Poll);
    };

    const Path directory_;
    const CefString port_;
    const FrameWriter frame_;
    const Clock::time_point started_ = Clock::now();
    uint32_t sequence_ = 0;
    int width_ = 800, height_ = 500;
    bool visible_ = false, closing_ = false;
    CefRefPtr<CefBrowser> browser_;
    IMPLEMENT_REFCOUNTING(PageClient);
};

void PageClient::schedule() { CefPostDelayedTask(TID_UI, new Poll(this), 25); }

class PageApp final : public CefApp, public CefBrowserProcessHandler {
public:
    PageApp(Path directory, CefString port, std::wstring frameKey)
        : directory_(std::move(directory)), port_(std::move(port)), frameKey_(std::move(frameKey)) {}
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
    void OnBeforeCommandLineProcessing(const CefString &process, CefRefPtr<CefCommandLine> command) override {
        if (!process.empty()) return;
        command->AppendSwitchWithValue("host-resolver-rules", "MAP cra-cef-fixture.test 127.0.0.1");
        command->AppendSwitch("no-proxy-server");
        command->AppendSwitch("disable-background-networking");
    }
    void OnContextInitialized() override {
        PageClient::FrameWriter frame(craCefFrameOpenWriter(reinterpret_cast<const uint16_t *>(frameKey_.c_str())),
                                     craCefFrameRelease);
        if (!frame) { CefQuitMessageLoop(); return; }
        CefWindowInfo view;
        view.SetAsWindowless(nullptr);
        CefBrowserSettings settings;
        settings.windowless_frame_rate = 25;
        settings.background_color = CefColorSetARGB(255, 255, 255, 255);
        if (!CefBrowserHost::CreateBrowser(view, new PageClient(directory_, port_, std::move(frame)),
                                           "about:blank", settings, nullptr, nullptr)) {
            CefQuitMessageLoop();
        }
    }
private:
    const Path directory_;
    const CefString port_;
    const std::wstring frameKey_;
    IMPLEMENT_REFCOUNTING(PageApp);
};
} // namespace

CEF_BOOTSTRAP_EXPORT int RunConsoleMain(int, char **, void *sandboxInfo, cef_version_info_t *) {
    if (!sandboxInfo || craHasNoSandboxSwitch()) return 10;
    const CefMainArgs args(GetModuleHandleW(nullptr));
    const int child = CefExecuteProcess(args, nullptr, sandboxInfo);
    if (child >= 0) return child;
    if (engineVersion() != "156.0.8078.96") return 11;
    const auto command = CefCommandLine::CreateCommandLine();
    command->InitFromString(GetCommandLineW());
    const Path directory(command->GetSwitchValue("cra-page").ToWString());
    const auto port = command->GetSwitchValue("cra-fixture-port");
    const auto frameKey = command->GetSwitchValue("cra-frame").ToWString();
    if (directory.empty() || port.empty() || frameKey.empty()) return 12;
    CefSettings settings;
    settings.no_sandbox = false;
    settings.windowless_rendering_enabled = true;
    CefString(&settings.root_cache_path).FromWString((directory / L"profile").native());
    CefString(&settings.cache_path).FromWString((directory / L"profile").native());
    CefRefPtr<PageApp> app(new PageApp(directory, port, frameKey));
    if (!CefInitialize(args, settings, app, sandboxInfo)) return 13;
    CefRunMessageLoop();
    CefShutdown();
    return 0;
}
