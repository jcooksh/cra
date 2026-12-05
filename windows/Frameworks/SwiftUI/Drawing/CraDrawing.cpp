#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <objbase.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <limits>
#include <memory>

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

ComPtr<IWICImagingFactory> imagingFactory() {
    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf())))) return nullptr;
    return factory;
}

ComPtr<IWICBitmapDecoder> fileDecoder(IWICImagingFactory *factory, const uint16_t *path) {
    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateDecoderFromFilename(reinterpret_cast<const wchar_t *>(path), nullptr,
                                                  GENERIC_READ, WICDecodeMetadataCacheOnLoad, &decoder))) return nullptr;
    return decoder;
}

ComPtr<IWICFormatConverter> convert(IWICImagingFactory *factory, IWICBitmapSource *source, REFWICPixelFormatGUID format) {
    ComPtr<IWICFormatConverter> converter;
    if (FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(source, format, WICBitmapDitherTypeNone,
                                     nullptr, 0, WICBitmapPaletteTypeCustom))) return nullptr;
    return converter;
}

// Match the bitmap CGContext's allocation limit and keep all WIC lengths in UINT.
bool bitmapSize(UINT width, UINT height) {
    return width && height && width <= 16777216 / height;
}

using ImageBuffer = std::unique_ptr<BYTE, decltype(&CoTaskMemFree)>;

bool decode(IWICImagingFactory *factory, IWICBitmapDecoder *decoder, CraImagePixels &output) {
    ComPtr<IWICBitmapFrameDecode> frame;
    UINT width = 0, height = 0;
    if (FAILED(decoder->GetFrame(0, &frame)) || FAILED(frame->GetSize(&width, &height)) ||
        !bitmapSize(width, height)) return false;
    auto converter = convert(factory, frame.Get(), GUID_WICPixelFormat32bppPBGRA);
    if (!converter) return false;
    const UINT stride = width * 4, size = stride * height;
    ImageBuffer pixels(static_cast<BYTE *>(CoTaskMemAlloc(size)), CoTaskMemFree);
    if (!pixels || FAILED(converter->CopyPixels(nullptr, stride, size, pixels.get()))) return false;
    output = {pixels.release(), width, height};
    return true;
}

bool paint(HDC dc, IWICBitmapSource *source, IWICImagingFactory *factory,
           int x, int y, UINT width, UINT height) {
    if (!width || !height || width > std::numeric_limits<UINT>::max() / 4 ||
        height > std::numeric_limits<UINT>::max() / (width * 4) ||
        width > static_cast<UINT>(std::numeric_limits<LONG>::max()) ||
        height > static_cast<UINT>(std::numeric_limits<LONG>::max())) return false;

    auto converter = convert(factory, source, GUID_WICPixelFormat32bppPBGRA);
    if (!converter) return false;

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

    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = fileDecoder(factory.Get(), path);
    if (!decoder) return 0;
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

int32_t craDecodeImageFile(const uint16_t *path, CraImagePixels *output) {
    if (!path || !output) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = fileDecoder(factory.Get(), path);
    return decoder && decode(factory.Get(), decoder.Get(), *output);
}

int32_t craDecodeImageData(const uint8_t *bytes, uint32_t size, CraImagePixels *output) {
    if (!bytes || !size || !output) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), size)) ||
        FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder))) return 0;
    return decode(factory.Get(), decoder.Get(), *output);
}

int32_t craEncodeImagePNG(const uint8_t *rgba, uint32_t width, uint32_t height, uint32_t stride,
                          uint8_t **bytes, uint32_t *size) {
    if (!rgba || !bytes || !size || !bitmapSize(width, height) || stride < width * 4 ||
        stride > std::numeric_limits<UINT>::max() / height) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    ComPtr<IWICBitmap> bitmap;
    if (FAILED(factory->CreateBitmapFromMemory(width, height, GUID_WICPixelFormat32bppPRGBA,
                                               stride, stride * height, const_cast<BYTE *>(rgba), &bitmap))) return 0;

    // The bitmap context stores premultiplied RGBA. PNG stores straight alpha.
    auto source = convert(factory.Get(), bitmap.Get(), GUID_WICPixelFormat32bppBGRA);
    if (!source) return 0;
    ComPtr<IStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    auto format = GUID_WICPixelFormat32bppBGRA;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
        FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
        FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
        FAILED(encoder->CreateNewFrame(&frame, nullptr)) || FAILED(frame->Initialize(nullptr)) ||
        FAILED(frame->SetSize(width, height)) || FAILED(frame->SetPixelFormat(&format)) ||
        format != GUID_WICPixelFormat32bppBGRA || FAILED(frame->WriteSource(source.Get(), nullptr)) ||
        FAILED(frame->Commit()) || FAILED(encoder->Commit())) return 0;

    STATSTG streamInfo{};
    LARGE_INTEGER origin{};
    if (FAILED(stream->Stat(&streamInfo, STATFLAG_NONAME)) || streamInfo.cbSize.HighPart || !streamInfo.cbSize.LowPart ||
        FAILED(stream->Seek(origin, STREAM_SEEK_SET, nullptr))) return 0;
    const ULONG length = streamInfo.cbSize.LowPart;
    ImageBuffer encoded(static_cast<BYTE *>(CoTaskMemAlloc(length)), CoTaskMemFree);
    ULONG read = 0;
    if (!encoded || FAILED(stream->Read(encoded.get(), length, &read)) || read != length) return 0;
    *bytes = encoded.release();
    *size = length;
    return 1;
}

void craFreeImageBuffer(void *buffer) { CoTaskMemFree(buffer); }
