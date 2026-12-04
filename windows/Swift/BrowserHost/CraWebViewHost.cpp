#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <objbase.h>
#include <wrl.h>
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>

#include <cmath>
#include <memory>
#include <new>
#include <string>

#include "CraWebViewHost.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Make;

namespace {
struct State;

struct PendingPopup {
    ComPtr<ICoreWebView2NewWindowRequestedEventArgs> event;
    ComPtr<ICoreWebView2Deferral> deferral;

    ~PendingPopup() { Complete(); }

    HRESULT Complete(ICoreWebView2 *destination = nullptr) {
        HRESULT status = destination ? event->put_NewWindow(destination) : S_OK;
        if (deferral) {
            deferral->Complete();
            deferral.Reset();
        }
        return status;
    }
};
}

struct CraWebView {
    std::shared_ptr<State> state;
};

struct CraWebViewPopupRequest {
    std::shared_ptr<State> opener;
    ICoreWebView2NewWindowRequestedEventArgs *event;
    bool consumed = false;
};

namespace {
static_assert(sizeof(wchar_t) == sizeof(uint16_t));

const wchar_t *Wide(const uint16_t *text) { return reinterpret_cast<const wchar_t *>(text); }
const uint16_t *Utf16(const wchar_t *text) { return reinterpret_cast<const uint16_t *>(text); }

struct CoTaskText {
    wchar_t *value = nullptr;
    ~CoTaskText() { CoTaskMemFree(value); }
};

struct State {
    CraWebView *handle = nullptr;
    HWND parent = nullptr;
    std::wstring folder;
    std::wstring profile;
    BOOL inPrivate = FALSE;
    CraWebViewEventCallback event = nullptr;
    CraWebViewPopupCallback popup = nullptr;
    CraWebViewAcceleratorCallback accelerator = nullptr;
    void *context = nullptr;
    ComPtr<ICoreWebView2Environment> environment;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> browser;
    std::shared_ptr<PendingPopup> pendingPopup;
    EventRegistrationToken runtimeUpdateToken{};
    bool subscribedToRuntimeUpdates = false;
    RECT bounds{};
    BOOL visible = TRUE;

    void Emit(int32_t kind, const wchar_t *text = nullptr, int32_t detail = 0) {
        if (handle && event)
            event(context, handle, kind, Utf16(text), detail);
    }

    void Fail(const wchar_t *operation, HRESULT status) {
        pendingPopup.reset();
        Emit(CraWebViewError, operation, status);
    }

    void EmitHistory() {
        BOOL back = FALSE, forward = FALSE;
        if (browser) {
            browser->get_CanGoBack(&back);
            browser->get_CanGoForward(&forward);
        }
        Emit(CraWebViewHistory, nullptr, (back ? 1 : 0) | (forward ? 2 : 0));
    }

    void EmitAudio(ICoreWebView2 *sender) {
        ComPtr<ICoreWebView2_8> audio;
        if (SUCCEEDED(sender->QueryInterface(IID_PPV_ARGS(&audio)))) {
            BOOL audible = FALSE, muted = FALSE;
            audio->get_IsDocumentPlayingAudio(&audible);
            audio->get_IsMuted(&muted);
            Emit(CraWebViewAudio, nullptr, (audible ? 1 : 0) | (muted ? 2 : 0));
        }
    }

    void Close() {
        handle = nullptr;
        event = nullptr;
        popup = nullptr;
        accelerator = nullptr;
        context = nullptr;
        pendingPopup.reset();
        if (environment && subscribedToRuntimeUpdates)
            environment->remove_NewBrowserVersionAvailable(runtimeUpdateToken);
        if (controller)
            controller->Close();
        browser.Reset();
        controller.Reset();
        environment.Reset();
    }
};

void AddOptionalEvents(const std::shared_ptr<State> &state) {
    const std::weak_ptr<State> weak = state;
    EventRegistrationToken token{};
    auto browser = state->browser;
    ComPtr<ICoreWebView2_4> downloads;
    if (SUCCEEDED(browser.As(&downloads))) {
        downloads->add_DownloadStarting(Callback<ICoreWebView2DownloadStartingEventHandler>(
            [weak](ICoreWebView2 *, ICoreWebView2DownloadStartingEventArgs *args) -> HRESULT {
                if (auto state = weak.lock()) {
                    CoTaskText path;
                    args->get_ResultFilePath(&path.value);
                    state->Emit(CraWebViewDownload, path.value);
                }
                return S_OK;
            }).Get(), &token);
    }

    ComPtr<ICoreWebView2_8> audio;
    if (SUCCEEDED(browser.As(&audio))) {
        audio->add_IsDocumentPlayingAudioChanged(Callback<ICoreWebView2IsDocumentPlayingAudioChangedEventHandler>(
            [weak](ICoreWebView2 *sender, IUnknown *) -> HRESULT {
                if (auto state = weak.lock()) state->EmitAudio(sender);
                return S_OK;
            }).Get(), &token);
        audio->add_IsMutedChanged(Callback<ICoreWebView2IsMutedChangedEventHandler>(
            [weak](ICoreWebView2 *sender, IUnknown *) -> HRESULT {
                if (auto state = weak.lock()) state->EmitAudio(sender);
                return S_OK;
            }).Get(), &token);
    }
}

void AddPageEvents(const std::shared_ptr<State> &state) {
    const std::weak_ptr<State> weak = state;
    EventRegistrationToken token{};
    auto browser = state->browser;
    browser->add_SourceChanged(Callback<ICoreWebView2SourceChangedEventHandler>(
        [weak](ICoreWebView2 *sender, ICoreWebView2SourceChangedEventArgs *) -> HRESULT {
            if (auto state = weak.lock()) {
                CoTaskText url;
                if (SUCCEEDED(sender->get_Source(&url.value))) state->Emit(CraWebViewSource, url.value);
            }
            return S_OK;
        }).Get(), &token);
    browser->add_DocumentTitleChanged(Callback<ICoreWebView2DocumentTitleChangedEventHandler>(
        [weak](ICoreWebView2 *sender, IUnknown *) -> HRESULT {
            if (auto state = weak.lock()) {
                CoTaskText title;
                if (SUCCEEDED(sender->get_DocumentTitle(&title.value))) state->Emit(CraWebViewTitle, title.value);
            }
            return S_OK;
        }).Get(), &token);
    browser->add_HistoryChanged(Callback<ICoreWebView2HistoryChangedEventHandler>(
        [weak](ICoreWebView2 *, IUnknown *) -> HRESULT {
            if (auto state = weak.lock()) state->EmitHistory();
            return S_OK;
        }).Get(), &token);
    browser->add_NavigationStarting(Callback<ICoreWebView2NavigationStartingEventHandler>(
        [weak](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *args) -> HRESULT {
            if (auto state = weak.lock()) {
                CoTaskText url;
                args->get_Uri(&url.value);
                state->Emit(CraWebViewLoading, url.value, 1);
            }
            return S_OK;
        }).Get(), &token);
    browser->add_NavigationCompleted(Callback<ICoreWebView2NavigationCompletedEventHandler>(
        [weak](ICoreWebView2 *, ICoreWebView2NavigationCompletedEventArgs *args) -> HRESULT {
            if (auto state = weak.lock()) {
                BOOL succeeded = FALSE;
                COREWEBVIEW2_WEB_ERROR_STATUS error = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
                args->get_IsSuccess(&succeeded);
                if (!succeeded) args->get_WebErrorStatus(&error);
                state->Emit(CraWebViewLoading, nullptr, 0);
                state->Emit(CraWebViewNavigationComplete, nullptr, succeeded ? 0 : static_cast<int32_t>(error));
            }
            return S_OK;
        }).Get(), &token);
    browser->add_NewWindowRequested(Callback<ICoreWebView2NewWindowRequestedEventHandler>(
        [weak](ICoreWebView2 *, ICoreWebView2NewWindowRequestedEventArgs *args) -> HRESULT {
            args->put_Handled(TRUE);
            BOOL userGesture = FALSE;
            args->get_IsUserInitiated(&userGesture);
            if (auto state = weak.lock(); state && state->handle && userGesture) {
                CoTaskText url;
                args->get_Uri(&url.value);
                if (state->popup) {
                    CraWebViewPopupRequest request{state, args};
                    state->popup(state->context, state->handle, Utf16(url.value), &request);
                } else {
                    state->Emit(CraWebViewNewWindow, url.value);
                }
            }
            return S_OK;
        }).Get(), &token);
    browser->add_WindowCloseRequested(Callback<ICoreWebView2WindowCloseRequestedEventHandler>(
        [weak](ICoreWebView2 *, IUnknown *) -> HRESULT {
            if (auto state = weak.lock()) state->Emit(CraWebViewWindowClose);
            return S_OK;
        }).Get(), &token);
    browser->add_ContainsFullScreenElementChanged(Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
        [weak](ICoreWebView2 *sender, IUnknown *) -> HRESULT {
            if (auto state = weak.lock()) {
                BOOL full = FALSE;
                sender->get_ContainsFullScreenElement(&full);
                state->Emit(CraWebViewFullScreen, nullptr, full ? 1 : 0);
            }
            return S_OK;
        }).Get(), &token);
    browser->add_ProcessFailed(Callback<ICoreWebView2ProcessFailedEventHandler>(
        [weak](ICoreWebView2 *, ICoreWebView2ProcessFailedEventArgs *args) -> HRESULT {
            if (auto state = weak.lock()) {
                COREWEBVIEW2_PROCESS_FAILED_KIND kind{};
                args->get_ProcessFailedKind(&kind);
                state->Emit(CraWebViewProcessFailed, nullptr, static_cast<int32_t>(kind));
            }
            return S_OK;
        }).Get(), &token);

    AddOptionalEvents(state);
}

void AddAcceleratorEvent(const std::shared_ptr<State> &state) {
    std::weak_ptr<State> weak = state;
    EventRegistrationToken token{};
    state->controller->add_AcceleratorKeyPressed(Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
        [weak](ICoreWebView2Controller *, ICoreWebView2AcceleratorKeyPressedEventArgs *args) -> HRESULT {
            auto state = weak.lock();
            if (!state || !state->handle || !state->accelerator) return S_OK;

            COREWEBVIEW2_KEY_EVENT_KIND kind{};
            args->get_KeyEventKind(&kind);
            if (kind != COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN && kind != COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN)
                return S_OK;

            UINT key = 0;
            COREWEBVIEW2_PHYSICAL_KEY_STATUS physical{};
            args->get_VirtualKey(&key);
            args->get_PhysicalKeyStatus(&physical);
            const auto pressed = [](int button) { return GetKeyState(button) < 0; };
            uint32_t modifiers = (pressed(VK_SHIFT) ? CraWebViewKeyShift : 0)
                | (pressed(VK_CONTROL) ? CraWebViewKeyControl : 0)
                | (pressed(VK_MENU) ? CraWebViewKeyAlt : 0)
                | (physical.WasKeyDown ? CraWebViewKeyRepeat : 0);
            if (state->accelerator(state->context, state->handle, key, modifiers))
                args->put_Handled(TRUE);
            return S_OK;
        }).Get(), &token);
}

HRESULT FinishController(const std::shared_ptr<State> &state, ICoreWebView2Controller *controller) {
    if (!state->handle) {
        controller->Close();
        return E_ABORT;
    }

    state->controller = controller;
    HRESULT status = controller->get_CoreWebView2(&state->browser);
    if (FAILED(status)) return status;

    ComPtr<ICoreWebView2Settings> settings;
    status = state->browser->get_Settings(&settings);
    if (FAILED(status)) return status;

    // The desktop host never exposes a privileged bridge to arbitrary websites.
    if (FAILED(status = settings->put_AreHostObjectsAllowed(FALSE))) return status;
    if (FAILED(status = settings->put_IsWebMessageEnabled(FALSE))) return status;
    if (FAILED(status = controller->put_Bounds(state->bounds))) return status;
    if (FAILED(status = controller->put_IsVisible(state->visible))) return status;
    AddPageEvents(state);
    AddAcceleratorEvent(state);

    if (state->pendingPopup) {
        status = state->pendingPopup->Complete(state->browser.Get());
        state->pendingPopup.reset();
        if (FAILED(status)) return status;
    }

    CoTaskText version;
    state->environment->get_BrowserVersionString(&version.value);
    state->Emit(CraWebViewReady, version.value);
    return S_OK;
}

HRESULT StartController(const std::shared_ptr<State> &state, ICoreWebView2Environment *environment) {
    state->environment = environment;
    const std::weak_ptr<State> weak = state;
    state->subscribedToRuntimeUpdates = SUCCEEDED(environment->add_NewBrowserVersionAvailable(
        Callback<ICoreWebView2NewBrowserVersionAvailableEventHandler>(
            [weak](ICoreWebView2Environment *, IUnknown *) -> HRESULT {
                if (auto live = weak.lock()) live->Emit(CraWebViewRuntimeUpdate);
                return S_OK;
            }).Get(), &state->runtimeUpdateToken));

    ComPtr<ICoreWebView2Environment10> profileEnvironment;
    HRESULT status = state->environment.As(&profileEnvironment);
    if (FAILED(status)) return status;
    ComPtr<ICoreWebView2ControllerOptions> options;
    if (FAILED(status = profileEnvironment->CreateCoreWebView2ControllerOptions(&options))) return status;
    if (FAILED(status = options->put_ProfileName(state->profile.c_str()))) return status;
    if (FAILED(status = options->put_IsInPrivateModeEnabled(state->inPrivate))) return status;

    return profileEnvironment->CreateCoreWebView2ControllerWithOptions(state->parent, options.Get(),
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [weak](HRESULT status, ICoreWebView2Controller *controller) -> HRESULT {
                if (auto live = weak.lock(); live && live->handle) {
                    if (SUCCEEDED(status) && controller) status = FinishController(live, controller);
                    if (FAILED(status) || !controller)
                        live->Fail(L"Initialize browser controller", FAILED(status) ? status : E_FAIL);
                } else if (controller) {
                    controller->Close();
                }
                return S_OK;
            }).Get());
}

std::unique_ptr<CraWebView> CreateView(HWND parent, const wchar_t *folder, const wchar_t *profile, BOOL inPrivate,
    CraWebViewEventCallback callback, void *context) {
    auto view = std::make_unique<CraWebView>();
    auto state = std::make_shared<State>();
    view->state = state;
    state->handle = view.get();
    state->parent = parent;
    state->folder = folder;
    state->profile = profile;
    state->inPrivate = inPrivate;
    state->event = callback;
    state->context = context;
    GetClientRect(parent, &state->bounds);
    return view;
}

HRESULT StartEnvironment(const std::shared_ptr<State> &state) {
    const std::weak_ptr<State> weak = state;
    auto options = Make<CoreWebView2EnvironmentOptions>();
    if (!options) return E_OUTOFMEMORY;
    ComPtr<ICoreWebView2EnvironmentOptions6> extensionOptions;
    if (SUCCEEDED(options.As(&extensionOptions))) extensionOptions->put_AreBrowserExtensionsEnabled(TRUE);

    return CreateCoreWebView2EnvironmentWithOptions(nullptr, state->folder.c_str(), options.Get(),
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak](HRESULT status, ICoreWebView2Environment *environment) -> HRESULT {
                if (auto live = weak.lock(); live && live->handle) {
                    if (FAILED(status) || !environment) {
                        live->Fail(L"Load Microsoft Edge WebView2 Runtime", FAILED(status) ? status : E_FAIL);
                    } else if (FAILED(status = StartController(live, environment))) {
                        live->Fail(L"Create browser controller", status);
                    }
                }
                return S_OK;
            }).Get());
}
}

CraWebView *CraWebViewCreate(void *parentHwnd, const uint16_t *dataFolder, const uint16_t *profileName,
    int32_t isPrivate, CraWebViewEventCallback callback, void *context) {
    const auto parent = static_cast<HWND>(parentHwnd);
    if (!parent || !dataFolder || !profileName || !IsWindow(parent)) return nullptr;
    try {
        auto view = CreateView(parent, Wide(dataFolder), Wide(profileName), isPrivate ? TRUE : FALSE, callback, context);
        HRESULT status = StartEnvironment(view->state);
        if (FAILED(status)) view->state->Fail(L"Start Microsoft Edge WebView2 Runtime", status);
        return view.release();
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

CraWebView *CraWebViewCreatePopup(void *parentHwnd, CraWebViewPopupRequest *request,
    CraWebViewEventCallback callback, void *context) {
    const auto parent = static_cast<HWND>(parentHwnd);
    if (!parent || !request || request->consumed || !IsWindow(parent)) return nullptr;
    try {
        auto opener = request->opener;
        if (!opener->handle || !opener->environment) return nullptr;
        auto pending = std::make_shared<PendingPopup>();
        pending->event = request->event;
        if (FAILED(request->event->GetDeferral(&pending->deferral))) return nullptr;
        request->consumed = true;
        auto view = CreateView(parent, opener->folder.c_str(), opener->profile.c_str(), opener->inPrivate, callback, context);
        view->state->pendingPopup = pending;
        HRESULT status = StartController(view->state, opener->environment.Get());
        if (FAILED(status)) view->state->Fail(L"Create popup browser controller", status);
        return view.release();
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

void CraWebViewDestroy(CraWebView *view) {
    if (!view) return;
    view->state->Close();
    delete view;
}

void CraWebViewSetPopupCallback(CraWebView *view, CraWebViewPopupCallback callback) {
    if (view) view->state->popup = callback;
}

void CraWebViewSetAcceleratorCallback(CraWebView *view, CraWebViewAcceleratorCallback callback) {
    if (view) view->state->accelerator = callback;
}

int32_t CraWebViewSetBounds(CraWebView *view, int32_t x, int32_t y, int32_t width, int32_t height) {
    if (!view || width < 0 || height < 0) return E_INVALIDARG;
    auto &state = *view->state;
    state.bounds = RECT{x, y, x + width, y + height};
    if (!state.controller) return S_OK;
    HRESULT status = state.controller->put_Bounds(state.bounds);
    if (SUCCEEDED(status)) state.controller->NotifyParentWindowPositionChanged();
    return status;
}

int32_t CraWebViewSetVisible(CraWebView *view, int32_t visible) {
    if (!view) return E_INVALIDARG;
    auto &state = *view->state;
    state.visible = visible ? TRUE : FALSE;
    return state.controller ? state.controller->put_IsVisible(state.visible) : S_OK;
}

int32_t CraWebViewNavigate(CraWebView *view, const uint16_t *url) {
    if (!view || !url) return E_INVALIDARG;
    return view->state->browser ? view->state->browser->Navigate(Wide(url)) : E_PENDING;
}

int32_t CraWebViewBack(CraWebView *view) {
    return view && view->state->browser ? view->state->browser->GoBack() : E_PENDING;
}

int32_t CraWebViewForward(CraWebView *view) {
    return view && view->state->browser ? view->state->browser->GoForward() : E_PENDING;
}

int32_t CraWebViewReload(CraWebView *view) {
    return view && view->state->browser ? view->state->browser->Reload() : E_PENDING;
}

int32_t CraWebViewStop(CraWebView *view) {
    return view && view->state->browser ? view->state->browser->Stop() : E_PENDING;
}

int32_t CraWebViewFocus(CraWebView *view) {
    return view && view->state->controller
        ? view->state->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC) : E_PENDING;
}

int32_t CraWebViewPrint(CraWebView *view) {
    if (!view || !view->state->browser) return E_PENDING;
    ComPtr<ICoreWebView2_16> printing;
    HRESULT status = view->state->browser.As(&printing);
    return SUCCEEDED(status) ? printing->ShowPrintUI(COREWEBVIEW2_PRINT_DIALOG_KIND_BROWSER) : status;
}

int32_t CraWebViewShowDevTools(CraWebView *view) {
    return view && view->state->browser ? view->state->browser->OpenDevToolsWindow() : E_PENDING;
}

int32_t CraWebViewShowDownloads(CraWebView *view) {
    if (!view || !view->state->browser) return E_PENDING;
    ComPtr<ICoreWebView2_9> downloads;
    HRESULT status = view->state->browser.As(&downloads);
    return SUCCEEDED(status) ? downloads->OpenDefaultDownloadDialog() : status;
}

int32_t CraWebViewSetMuted(CraWebView *view, int32_t muted) {
    if (!view || !view->state->browser) return E_PENDING;
    ComPtr<ICoreWebView2_8> audio;
    HRESULT status = view->state->browser.As(&audio);
    return SUCCEEDED(status) ? audio->put_IsMuted(muted ? TRUE : FALSE) : status;
}

int32_t CraWebViewSetZoom(CraWebView *view, double factor) {
    if (!std::isfinite(factor) || factor < 0.25 || factor > 5) return E_INVALIDARG;
    return view && view->state->controller ? view->state->controller->put_ZoomFactor(factor) : E_PENDING;
}

int32_t CraWebViewExecuteScript(CraWebView *view, const uint16_t *script, CraWebViewScriptCallback callback, void *context) {
    if (!view || !script || !callback) return E_INVALIDARG;
    if (!view->state->browser) return E_PENDING;
    return view->state->browser->ExecuteScript(Wide(script), Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
        [callback, context](HRESULT result, PCWSTR json) -> HRESULT {
            callback(context, result, Utf16(json));
            return S_OK;
        }).Get());
}
