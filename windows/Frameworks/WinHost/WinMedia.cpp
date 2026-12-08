#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfmediaengine.h>
#include <mfreadwrite.h>
#include <oleauto.h>
#include <wrl/client.h>
#include <atomic>
#include <cmath>
#include <cstring>
#include <cwchar>
#include <memory>
#include "WinHost.h"

#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "oleaut32.lib")

using Microsoft::WRL::ComPtr;

namespace {
template <typename Function>
Function mediaFunction(HMODULE module, const char *name) {
    auto address = GetProcAddress(module, name);
    Function function = nullptr;
    static_assert(sizeof(function) == sizeof(address));
    std::memcpy(&function, &address, sizeof(function));
    return function;
}

// Open Media Foundation only when a preview needs it. Windows can omit the
// Media Feature Pack, in which case the preview can retain its thumbnail.
class MediaRuntime {
    HMODULE module_ = LoadLibraryExW(L"mfplat.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);

public:
    decltype(&MFStartup) startup = module_ ? mediaFunction<decltype(startup)>(module_, "MFStartup") : nullptr;
    decltype(&MFShutdown) shutdown = module_ ? mediaFunction<decltype(shutdown)>(module_, "MFShutdown") : nullptr;
    decltype(&MFCreateAttributes) createAttributes = module_
        ? mediaFunction<decltype(createAttributes)>(module_, "MFCreateAttributes") : nullptr;

    ~MediaRuntime() { if (module_) FreeLibrary(module_); }
    explicit operator bool() const { return startup && shutdown && createAttributes; }
};

class MediaNotifications final : public IMFMediaEngineNotify {
    std::atomic<ULONG> references_{1};

public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **object) override {
        if (!object) return E_POINTER;
        *object = nullptr;
        if (id != __uuidof(IUnknown) && id != __uuidof(IMFMediaEngineNotify)) return E_NOINTERFACE;
        *object = static_cast<IMFMediaEngineNotify *>(this);
        AddRef();
        return S_OK;
    }

    ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }
    ULONG STDMETHODCALLTYPE Release() override {
        const ULONG remaining = --references_;
        if (!remaining) delete this;
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE EventNotify(DWORD event, DWORD_PTR first, DWORD) override {
        if (event == MF_MEDIA_ENGINE_EVENT_NOTIFYSTABLESTATE) SetEvent(reinterpret_cast<HANDLE>(first));
        return S_OK;
    }
};
} // namespace

struct CraMediaPlayer {
    MediaRuntime runtime;
    bool comInitialized = false;
    bool mediaStarted = false;
    HWND child = nullptr;
    ComPtr<IMFMediaEngine> engine;

    ~CraMediaPlayer() {
        if (engine) engine->Shutdown();
        engine.Reset();
        if (child) DestroyWindow(child);
        if (mediaStarted) runtime.shutdown();
        if (comInitialized) CoUninitialize();
    }
};

CraMediaPlayer *craMediaPlayerOpen(void *parent, const uint16_t *fileURL) {
    if (!fileURL) return nullptr;
    auto *url = reinterpret_cast<const wchar_t *>(fileURL);
    if (wcslen(url) < 5 || CompareStringOrdinal(url, 5, L"file:", 5, TRUE) != CSTR_EQUAL) return nullptr;
    auto window = static_cast<HWND>(parent);
    if (GetWindowThreadProcessId(window, nullptr) != GetCurrentThreadId()) return nullptr;

    auto player = std::make_unique<CraMediaPlayer>();
    if (!player->runtime) return nullptr;
    const HRESULT apartment = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE) return nullptr;
    player->comInitialized = SUCCEEDED(apartment);
    if (FAILED(player->runtime.startup(MF_VERSION, MFSTARTUP_FULL))) return nullptr;
    player->mediaStarted = true;
    player->child = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_CLIPSIBLINGS | SS_BLACKRECT,
                                    0, 0, 0, 0, window, nullptr, nullptr, nullptr);
    if (!player->child) return nullptr;

    ComPtr<MediaNotifications> notifications;
    notifications.Attach(new MediaNotifications());
    ComPtr<IMFAttributes> attributes;
    ComPtr<IMFMediaEngineClassFactory> factory;
    if (FAILED(player->runtime.createAttributes(&attributes, 2)) ||
        FAILED(attributes->SetUnknown(MF_MEDIA_ENGINE_CALLBACK, notifications.Get())) ||
        FAILED(attributes->SetUINT64(MF_MEDIA_ENGINE_PLAYBACK_HWND, reinterpret_cast<UINT_PTR>(player->child))) ||
        FAILED(CoCreateInstance(CLSID_MFMediaEngineClassFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf()))) ||
        FAILED(factory->CreateInstance(0, attributes.Get(), player->engine.GetAddressOf()))) return nullptr;

    BSTR source = SysAllocString(url);
    if (!source) return nullptr;
    const HRESULT opened = player->engine->SetSource(source);
    SysFreeString(source);
    if (FAILED(opened) || FAILED(player->engine->Play())) return nullptr;
    return player.release();
}

void craMediaPlayerClose(CraMediaPlayer *player) { delete player; }

void craMediaPlayerPlace(CraMediaPlayer *player, int x, int y, int width, int height) {
    if (!player || width <= 0 || height <= 0) return;
    SetWindowPos(player->child, HWND_TOP, x, y, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

void craMediaPlayerHide(CraMediaPlayer *player) {
    if (player) ShowWindow(player->child, SW_HIDE);
}

int craMediaPlayerRead(CraMediaPlayer *player, CraMediaPlayerState *state) {
    if (!player || !state) return 0;
    auto &engine = player->engine;
    *state = {};
    ComPtr<IMFMediaError> error;
    state->failed = SUCCEEDED(engine->GetError(&error)) && error && error->GetErrorCode() != MF_MEDIA_ENGINE_ERR_NOERROR;
    DWORD width = 0, height = 0;
    if (SUCCEEDED(engine->GetNativeVideoSize(&width, &height))) {
        state->width = width;
        state->height = height;
    }
    const double position = engine->GetCurrentTime(), duration = engine->GetDuration();
    if (std::isfinite(position)) state->position = position;
    if (std::isfinite(duration)) state->duration = duration;
    state->playing = !state->failed && !engine->IsPaused() && !engine->IsEnded();
    return 1;
}

int craMediaPlayerToggle(CraMediaPlayer *player) {
    if (!player) return 0;
    auto &engine = player->engine;
    if (engine->IsEnded()) {
        if (FAILED(engine->SetCurrentTime(0))) return 0;
        return SUCCEEDED(engine->Play());
    }
    return SUCCEEDED(engine->IsPaused() ? engine->Play() : engine->Pause());
}

int craReadVideoMetadata(const uint16_t *path, CraVideoMetadata *metadata) {
    if (!metadata) return 0;
    *metadata = {};
    if (!path) return 0;
    const auto filename = reinterpret_cast<const wchar_t *>(path);
    const DWORD attributes = GetFileAttributesW(filename);
    if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return 0;

    MediaRuntime runtime;
    if (!runtime) return 0;
    const HMODULE readWrite = LoadLibraryExW(L"mfreadwrite.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!readWrite) return 0;
    const auto createReader = mediaFunction<decltype(&MFCreateSourceReaderFromURL)>(readWrite, "MFCreateSourceReaderFromURL");
    const HRESULT apartment = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (!createReader || (FAILED(apartment) && apartment != RPC_E_CHANGED_MODE)) {
        if (SUCCEEDED(apartment)) CoUninitialize();
        FreeLibrary(readWrite);
        return 0;
    }
    int success = 0;
    if (SUCCEEDED(runtime.startup(MF_VERSION, MFSTARTUP_LITE))) {
        {
            ComPtr<IMFSourceReader> reader;
            ComPtr<IMFMediaType> type;
            UINT32 width = 0, height = 0, rotation = 0;
            if (SUCCEEDED(createReader(filename, nullptr, &reader)) &&
                SUCCEEDED(reader->GetNativeMediaType(static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, &type)) &&
                SUCCEEDED(MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &width, &height)) && width && height) {
                const HRESULT rotationResult = type->GetUINT32(MF_MT_VIDEO_ROTATION, &rotation);
                if ((SUCCEEDED(rotationResult) || rotationResult == MF_E_ATTRIBUTENOTFOUND) &&
                    (rotation == 0 || rotation == 90 || rotation == 180 || rotation == 270)) {
                    *metadata = {width, height, rotation};
                    success = 1;
                }
            }
        }
        runtime.shutdown();
    }
    if (SUCCEEDED(apartment)) CoUninitialize();
    FreeLibrary(readWrite);
    return success;
}
