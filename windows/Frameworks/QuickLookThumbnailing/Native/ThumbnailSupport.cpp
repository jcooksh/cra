#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <shobjidl.h>
#include <thumbcache.h>
#include <wrl/client.h>
#include <algorithm>

#include "ThumbnailSupport.h"

using Microsoft::WRL::ComPtr;

namespace {
class Apartment {
    HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);

public:
    ~Apartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    HRESULT result() const { return status == RPC_E_CHANGED_MODE ? S_OK : status; }
};
}

int32_t craReadShellThumbnail(const uint16_t *path, uint32_t width, uint32_t height, CraImagePixels *output) {
    constexpr UINT maximumSize = 1024;
    const UINT requestedSize = std::max(width, height);
    if (!path || !output || !width || !height || requestedSize > maximumSize) return E_INVALIDARG;
    *output = {};

    auto file = reinterpret_cast<const wchar_t *>(path);
    DWORD attributes = GetFileAttributesW(file);
    if (attributes == INVALID_FILE_ATTRIBUTES) return HRESULT_FROM_WIN32(GetLastError());
    if (attributes & FILE_ATTRIBUTE_DIRECTORY) return HRESULT_FROM_WIN32(ERROR_DIRECTORY);

    Apartment apartment;
    if (FAILED(apartment.result())) return apartment.result();

    ComPtr<IShellItem> item;
    HRESULT status = SHCreateItemFromParsingName(file, nullptr, IID_PPV_ARGS(item.GetAddressOf()));
    if (FAILED(status)) return status;

    ComPtr<IThumbnailCache> cache;
    status = CoCreateInstance(__uuidof(LocalThumbnailCache), nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(cache.GetAddressOf()));
    if (FAILED(status)) return status;

    ComPtr<ISharedBitmap> thumbnail;
    // Windows extracts through its surrogate with the default extraction flags.
    status = cache->GetThumbnail(item.Get(), requestedSize, WTS_EXTRACT, &thumbnail, nullptr, nullptr);
    if (FAILED(status)) return status;
    if (!thumbnail) return E_UNEXPECTED;

    HBITMAP bitmap = nullptr;
    status = thumbnail->GetSharedBitmap(&bitmap);
    if (FAILED(status)) return status;

    WTS_ALPHATYPE format = WTSAT_UNKNOWN;
    status = thumbnail->GetFormat(&format);
    if (FAILED(status)) return status;
    // The bitmap remains owned by thumbnail until the copy completes.
    return craCopyWindowsBitmap(bitmap, format == WTSAT_ARGB, width, height, output) ? S_OK : E_FAIL;
}
