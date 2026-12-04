#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <objbase.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <limits>

#include "include/CraDrawing.h"

using Microsoft::WRL::ComPtr;

namespace {
class Apartment {
    HRESULT status = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

public:
    ~Apartment() { if (SUCCEEDED(status)) CoUninitialize(); }
    explicit operator bool() const { return SUCCEEDED(status) || status == RPC_E_CHANGED_MODE; }
};

WICBitmapInterpolationMode samplingMode(int32_t interpolation) {
    switch (interpolation) {
        case 0: return WICBitmapInterpolationModeNearestNeighbor;
        case 1: return WICBitmapInterpolationModeLinear;
        case 2: return WICBitmapInterpolationModeCubic;
        default: return WICBitmapInterpolationModeFant;
    }
}

bool paint(HDC dc, IWICBitmapSource *source, IWICImagingFactory *factory,
           int x, int y, UINT width, UINT height) {
    if (!width || !height || width > std::numeric_limits<UINT>::max() / 4 ||
        height > std::numeric_limits<UINT>::max() / (width * 4) ||
        width > static_cast<UINT>(std::numeric_limits<LONG>::max()) ||
        height > static_cast<UINT>(std::numeric_limits<LONG>::max())) return false;

    ComPtr<IWICFormatConverter> converter;
    if (FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(source, GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone,
                                     nullptr, 0, WICBitmapPaletteTypeCustom))) return false;

    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = static_cast<LONG>(width);
    info.bmiHeader.biHeight = -static_cast<LONG>(height);
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *pixels = nullptr;
    HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
    if (!bitmap) return false;

    const UINT stride = width * 4;
    bool painted = false;
    if (pixels && SUCCEEDED(converter->CopyPixels(nullptr, stride, stride * height, static_cast<BYTE *>(pixels)))) {
        if (HDC scratch = CreateCompatibleDC(dc)) {
            HGDIOBJ previous = SelectObject(scratch, bitmap);
            if (previous && previous != HGDI_ERROR) {
                const BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
                painted = AlphaBlend(dc, x, y, width, height, scratch, 0, 0, width, height, blend) != FALSE;
                SelectObject(scratch, previous);
            }
            DeleteDC(scratch);
        }
    }
    DeleteObject(bitmap);
    return painted;
}
} // namespace

int32_t craDrawImage(void *dc, const uint16_t *path, int32_t x, int32_t y, int32_t width, int32_t height,
                     int32_t resizable, int32_t interpolation) {
    if (!dc || !path || width < -1 || height < -1 || width == 0 || height == 0) return 0;
    Apartment apartment;
    if (!apartment) return 0;

    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf())))) return 0;

    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateDecoderFromFilename(reinterpret_cast<const wchar_t *>(path), nullptr,
                                                  GENERIC_READ, WICDecodeMetadataCacheOnLoad, &decoder))) return 0;
    ComPtr<IWICBitmapFrameDecode> frame;
    UINT imageWidth = 0, imageHeight = 0;
    if (FAILED(decoder->GetFrame(0, &frame)) || FAILED(frame->GetSize(&imageWidth, &imageHeight)) ||
        !imageWidth || !imageHeight) return 0;

    const UINT frameWidth = width < 0 ? imageWidth : static_cast<UINT>(width);
    const UINT frameHeight = height < 0 ? imageHeight : static_cast<UINT>(height);
    UINT drawWidth = imageWidth, drawHeight = imageHeight;
    IWICBitmapSource *source = frame.Get();
    ComPtr<IWICBitmapScaler> resized;
    if (resizable) {
        drawWidth = frameWidth;
        drawHeight = frameHeight;
        if (drawWidth != imageWidth || drawHeight != imageHeight) {
            if (FAILED(factory->CreateBitmapScaler(&resized)) ||
                FAILED(resized->Initialize(frame.Get(), drawWidth, drawHeight, samplingMode(interpolation)))) return 0;
            source = resized.Get();
        }
    }

    const int64_t left = static_cast<int64_t>(x) + (static_cast<int64_t>(frameWidth) - drawWidth) / 2;
    const int64_t top = static_cast<int64_t>(y) + (static_cast<int64_t>(frameHeight) - drawHeight) / 2;
    if (left < std::numeric_limits<int>::min() || left > std::numeric_limits<int>::max() ||
        top < std::numeric_limits<int>::min() || top > std::numeric_limits<int>::max()) return 0;
    return paint(static_cast<HDC>(dc), source, factory.Get(), static_cast<int>(left), static_cast<int>(top),
                 drawWidth, drawHeight) ? 1 : 0;
}
