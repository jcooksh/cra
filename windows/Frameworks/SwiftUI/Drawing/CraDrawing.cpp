#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <dwrite_2.h>
#include <objbase.h>
#include <wincodec.h>
#include <ocidl.h>
#include <wrl/client.h>
#include <algorithm>
#include <cmath>
#include <limits>
#include <memory>
#include <vector>

#include "include/CraDrawing.h"

#pragma comment(lib, "dwrite.lib")

#include "../../CoreGraphics/WindowsDrawing/GaussianBlur.h"

using Microsoft::WRL::ComPtr;

struct CraPrivateFont {
    ComPtr<IDWriteFactory2> factory;
    ComPtr<IDWriteFontFace> face;
};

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

ComPtr<IWICBitmapDecoder> imageDecoder(IWICImagingFactory *factory, CraWICInput input) {
    if (input.path) return fileDecoder(factory, input.path);
    if (!input.bytes || !input.byteCount) return nullptr;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(input.bytes), input.byteCount)) ||
        FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder))) return nullptr;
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

bool copyPixels(IWICImagingFactory *factory, IWICBitmapSource *source, CraImagePixels &output) {
    UINT width = 0, height = 0;
    if (FAILED(source->GetSize(&width, &height)) || !bitmapSize(width, height)) return false;
    auto converter = convert(factory, source, GUID_WICPixelFormat32bppPBGRA);
    if (!converter) return false;
    const UINT stride = width * 4, size = stride * height;
    ImageBuffer pixels(static_cast<BYTE *>(CoTaskMemAlloc(size)), CoTaskMemFree);
    if (!pixels || FAILED(converter->CopyPixels(nullptr, stride, size, pixels.get()))) return false;
    output = {pixels.release(), width, height};
    return true;
}

bool decode(IWICImagingFactory *factory, IWICBitmapDecoder *decoder, CraImagePixels &output) {
    ComPtr<IWICBitmapFrameDecode> frame;
    return SUCCEEDED(decoder->GetFrame(0, &frame)) && copyPixels(factory, frame.Get(), output);
}

ComPtr<IWICBitmapSource> fitBitmap(IWICImagingFactory *factory, IWICBitmapSource *source,
                                  UINT maxWidth, UINT maxHeight) {
    UINT width = 0, height = 0;
    if (FAILED(source->GetSize(&width, &height)) || !width || !height) return nullptr;
    if (width <= maxWidth && height <= maxHeight) return source;

    const double scale = std::min(double(maxWidth) / width, double(maxHeight) / height);
    const UINT fittedWidth = std::max(1u, static_cast<UINT>(width * scale));
    const UINT fittedHeight = std::max(1u, static_cast<UINT>(height * scale));
    ComPtr<IWICBitmapScaler> scaled;
    if (FAILED(factory->CreateBitmapScaler(&scaled)) ||
        FAILED(scaled->Initialize(source, fittedWidth, fittedHeight, WICBitmapInterpolationModeFant))) return nullptr;
    return scaled;
}

bool alphaChannel(IWICImagingFactory *factory, IWICBitmapFrameDecode *frame) {
    ComPtr<IWICPalette> palette;
    BOOL alpha = FALSE;
    if (SUCCEEDED(factory->CreatePalette(&palette)) && SUCCEEDED(frame->CopyPalette(palette.Get())) &&
        SUCCEEDED(palette->HasAlpha(&alpha))) return alpha != FALSE;

    WICPixelFormatGUID format;
    ComPtr<IWICComponentInfo> component;
    ComPtr<IWICPixelFormatInfo2> pixelFormat;
    return SUCCEEDED(frame->GetPixelFormat(&format)) &&
           SUCCEEDED(factory->CreateComponentInfo(format, &component)) &&
           SUCCEEDED(component.As(&pixelFormat)) &&
           SUCCEEDED(pixelFormat->SupportsTransparency(&alpha)) && alpha != FALSE;
}

WICBitmapTransformOptions exifTransform(IWICBitmapFrameDecode *frame) {
    ComPtr<IWICMetadataQueryReader> metadata;
    if (FAILED(frame->GetMetadataQueryReader(&metadata))) return WICBitmapTransformRotate0;

    static const wchar_t *paths[] = {L"/app1/ifd/{ushort=274}", L"/ifd/{ushort=274}",
                                     L"/eXIf/ifd/{ushort=274}"};
    unsigned orientation = 1;
    for (const auto path : paths) {
        PROPVARIANT property{};
        const bool found = SUCCEEDED(metadata->GetMetadataByName(path, &property)) && property.vt == VT_UI2;
        if (found) orientation = property.uiVal;
        PropVariantClear(&property);
        if (found) break;
    }
    switch (orientation) {
        case 2: return WICBitmapTransformFlipHorizontal;
        case 3: return WICBitmapTransformRotate180;
        case 4: return WICBitmapTransformFlipVertical;
        case 5: return static_cast<WICBitmapTransformOptions>(WICBitmapTransformRotate90 | WICBitmapTransformFlipVertical);
        case 6: return WICBitmapTransformRotate90;
        case 7: return static_cast<WICBitmapTransformOptions>(WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal);
        case 8: return WICBitmapTransformRotate270;
        default: return WICBitmapTransformRotate0;
    }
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

CraPrivateFont *craLoadPrivateFont(const uint16_t *path) {
    if (!path || !*path) return nullptr;
    auto font = std::make_unique<CraPrivateFont>();
    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_ISOLATED, __uuidof(IDWriteFactory2),
                                   reinterpret_cast<IUnknown **>(font->factory.GetAddressOf())))) return nullptr;

    ComPtr<IDWriteFontFile> file;
    if (FAILED(font->factory->CreateFontFileReference(reinterpret_cast<const wchar_t *>(path), nullptr,
                                                      file.GetAddressOf()))) return nullptr;
    BOOL supported = FALSE;
    DWRITE_FONT_FILE_TYPE fileType;
    DWRITE_FONT_FACE_TYPE faceType;
    UINT32 faces = 0;
    if (FAILED(file->Analyze(&supported, &fileType, &faceType, &faces)) || !supported || faces != 1) return nullptr;
    IDWriteFontFile *files[] = {file.Get()};
    if (FAILED(font->factory->CreateFontFace(faceType, 1, files, 0, DWRITE_FONT_SIMULATIONS_NONE,
                                             font->face.GetAddressOf()))) return nullptr;
    return font.release();
}

void craReleasePrivateFont(CraPrivateFont *font) { delete font; }

int32_t craRenderPrivateFontGlyph(CraPrivateFont *font, uint32_t scalar, uint32_t side, CraImagePixels *output) {
    if (!output) return 0;
    *output = {};
    if (!font || !side || side > 512 || scalar > 0x10FFFF || (scalar >= 0xD800 && scalar <= 0xDFFF)) return 0;

    UINT16 index = 0;
    if (FAILED(font->face->GetGlyphIndices(&scalar, 1, &index)) || !index) return 0;
    DWRITE_GLYPH_RUN run = {};
    run.fontFace = font->face.Get();
    run.fontEmSize = static_cast<FLOAT>(side);
    run.glyphCount = 1;
    run.glyphIndices = &index;
    ComPtr<IDWriteGlyphRunAnalysis> analysis;
    if (FAILED(font->factory->CreateGlyphRunAnalysis(&run, nullptr, DWRITE_RENDERING_MODE_NATURAL_SYMMETRIC,
                    DWRITE_MEASURING_MODE_NATURAL, DWRITE_GRID_FIT_MODE_DISABLED,
                    DWRITE_TEXT_ANTIALIAS_MODE_GRAYSCALE, 0, 0, analysis.GetAddressOf()))) return 0;

    // DirectWrite uses its one-byte alpha texture for grayscale coverage too.
    const auto texture = DWRITE_TEXTURE_ALIASED_1x1;
    RECT bounds;
    if (FAILED(analysis->GetAlphaTextureBounds(texture, &bounds)) || IsRectEmpty(&bounds)) return 0;
    const LONG box = static_cast<LONG>(side);
    const LONG left = bounds.left - (box - (bounds.right - bounds.left)) / 2;
    const LONG top = bounds.top - (box - (bounds.bottom - bounds.top)) / 2;
    const RECT imageBounds{left, top, left + box, top + box};
    const UINT area = side * side;
    std::vector<BYTE> coverage(area);
    if (FAILED(analysis->CreateAlphaTexture(texture, &imageBounds, coverage.data(), area))) return 0;

    ImageBuffer pixels(static_cast<BYTE *>(CoTaskMemAlloc(area * 4)), CoTaskMemFree);
    if (!pixels) return 0;
    for (UINT i = 0; i < area; ++i) {
        auto *pixel = pixels.get() + i * 4;
        pixel[0] = pixel[1] = pixel[2] = 0;
        pixel[3] = coverage[i];
    }
    *output = {pixels.release(), side, side};
    return 1;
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

int32_t craCopyWindowsIcon(void *icon, CraImagePixels *output) {
    if (!icon || !output) return 0;
    *output = {};
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    ComPtr<IWICBitmap> bitmap;
    return factory && SUCCEEDED(factory->CreateBitmapFromHICON(static_cast<HICON>(icon), &bitmap)) &&
           copyPixels(factory.Get(), bitmap.Get(), *output);
}

int32_t craDecodeImageData(const uint8_t *bytes, uint32_t size, CraImagePixels *output) {
    if (!bytes || !size || !output) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = imageDecoder(factory.Get(), {nullptr, bytes, size});
    return decoder && decode(factory.Get(), decoder.Get(), *output);
}

int32_t craCopyWindowsBitmap(void *bitmap, int32_t hasAlpha, uint32_t maxWidth, uint32_t maxHeight,
                             CraImagePixels *output) {
    if (!bitmap || !maxWidth || !maxHeight || !output) return 0;
    *output = {};
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;

    ComPtr<IWICBitmap> source;
    auto alpha = hasAlpha ? WICBitmapUsePremultipliedAlpha : WICBitmapIgnoreAlpha;
    if (FAILED(factory->CreateBitmapFromHBITMAP(static_cast<HBITMAP>(bitmap), nullptr, alpha, &source))) return 0;
    auto fitted = fitBitmap(factory.Get(), source.Get(), maxWidth, maxHeight);
    return fitted && copyPixels(factory.Get(), fitted.Get(), *output);
}

uint32_t craWICFrameCount(CraWICInput input) {
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = imageDecoder(factory.Get(), input);
    UINT count = 0;
    return decoder && SUCCEEDED(decoder->GetFrameCount(&count)) ? count : 0;
}

int32_t craWICFrameSize(CraWICInput input, uint32_t index, uint32_t *width, uint32_t *height) {
    if (!width || !height) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = imageDecoder(factory.Get(), input);
    ComPtr<IWICBitmapFrameDecode> frame;
    return decoder && SUCCEEDED(decoder->GetFrame(index, &frame)) && SUCCEEDED(frame->GetSize(width, height));
}

int32_t craDecodeWICFrame(CraWICInput input, uint32_t index, uint32_t side, int32_t oriented,
                          CraImagePixels *output, int32_t *hasAlpha) {
    if (!output || !hasAlpha) return 0;
    *output = {};
    *hasAlpha = 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    auto decoder = imageDecoder(factory.Get(), input);
    ComPtr<IWICBitmapFrameDecode> frame;
    if (!decoder || FAILED(decoder->GetFrame(index, &frame))) return 0;
    const auto transform = oriented ? exifTransform(frame.Get()) : WICBitmapTransformRotate0;
    ComPtr<IWICBitmapSource> source = frame;
    if (side) source = fitBitmap(factory.Get(), source.Get(), side, side);
    if (!source) return 0;

    if (transform != WICBitmapTransformRotate0) {
        UINT width = 0, height = 0;
        if (FAILED(source->GetSize(&width, &height)) || !bitmapSize(width, height)) return 0;
        ComPtr<IWICBitmap> buffered;
        ComPtr<IWICBitmapFlipRotator> rotator;
        if (FAILED(factory->CreateBitmapFromSource(source.Get(), WICBitmapCacheOnLoad, &buffered)) ||
            FAILED(factory->CreateBitmapFlipRotator(&rotator)) ||
            FAILED(rotator->Initialize(buffered.Get(), transform))) return 0;
        source = rotator;
    }
    if (!copyPixels(factory.Get(), source.Get(), *output)) return 0;
    *hasAlpha = alphaChannel(factory.Get(), frame.Get());
    return 1;
}

int32_t craCreateBlurredImage(const uint8_t *pixels, uint32_t width, uint32_t height,
                              uint32_t targetWidth, float sigma, CraImagePixels *output) {
    if (!output) return 0;
    *output = {};
    if (!pixels || !bitmapSize(width, height) || !targetWidth || targetWidth > 256 ||
        !(sigma > 0 && sigma <= 64)) return 0;
    const double scale = std::min(double(targetWidth) / width, 512.0 / height);
    const UINT smallWidth = std::max(1u, static_cast<UINT>(std::lround(width * scale)));
    const UINT smallHeight = std::max(1u, static_cast<UINT>(std::lround(height * scale)));
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    ComPtr<IWICBitmap> bitmap;
    ComPtr<IWICBitmapScaler> scaled;
    const auto interpolation = scale < 1 ? WICBitmapInterpolationModeFant : WICBitmapInterpolationModeCubic;
    if (FAILED(factory->CreateBitmapFromMemory(width, height, GUID_WICPixelFormat32bppPBGRA,
                                               width * 4, width * height * 4, const_cast<BYTE *>(pixels), &bitmap)) ||
        FAILED(factory->CreateBitmapScaler(&scaled)) ||
        FAILED(scaled->Initialize(bitmap.Get(), smallWidth, smallHeight, interpolation))) return 0;
    CraImagePixels image{};
    if (!copyPixels(factory.Get(), scaled.Get(), image)) return 0;
    ImageBuffer result(image.pixels, CoTaskMemFree);

    const float effectiveSigma = sigma * static_cast<float>(smallWidth) / static_cast<float>(targetWidth);
    const auto kernel = cra::blur::gaussianKernel(effectiveSigma);
    const size_t count = smallWidth * smallHeight * 4;
    std::vector<float> samples(result.get(), result.get() + count);
    std::vector<float> transposed(count);
    cra::blur::transposeRows<4>(samples.data(), transposed.data(), smallWidth, smallHeight, kernel);
    cra::blur::transposeRows<4>(transposed.data(), samples.data(), smallHeight, smallWidth, kernel);
    for (size_t i = 0; i < count; ++i) result.get()[i] = static_cast<BYTE>(std::lround(samples[i]));
    *output = {result.release(), smallWidth, smallHeight};
    return 1;
}

namespace {
int32_t encodeImage(const uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride,
                    REFWICPixelFormatGUID pixelFormat, REFGUID container, float quality,
                    uint8_t **bytes, uint32_t *size) {
    if (!pixels || !bytes || !size || !bitmapSize(width, height) || stride < width * 4 ||
        stride > std::numeric_limits<UINT>::max() / height) return 0;
    Apartment apartment;
    if (!apartment) return 0;
    auto factory = imagingFactory();
    if (!factory) return 0;
    ComPtr<IWICBitmap> bitmap;
    if (FAILED(factory->CreateBitmapFromMemory(width, height, pixelFormat,
                                               stride, stride * height, const_cast<BYTE *>(pixels), &bitmap))) return 0;

    // PNG and TIFF preserve straight alpha, while JPEG accepts opaque BGR.
    const bool jpeg = container == GUID_ContainerFormatJpeg;
    const auto requested = jpeg ? GUID_WICPixelFormat24bppBGR : GUID_WICPixelFormat32bppBGRA;
    auto source = convert(factory.Get(), bitmap.Get(), requested);
    if (!source) return 0;
    ComPtr<IStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    ComPtr<IPropertyBag2> options;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
        FAILED(factory->CreateEncoder(container, nullptr, &encoder)) ||
        FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
        FAILED(encoder->CreateNewFrame(&frame, jpeg ? options.GetAddressOf() : nullptr))) return 0;
    if (jpeg) {
        wchar_t name[] = L"ImageQuality";
        PROPBAG2 property{};
        property.pstrName = name;
        VARIANT value{};
        value.vt = VT_R4;
        value.fltVal = quality;
        if (!options || FAILED(options->Write(1, &property, &value))) return 0;
    }
    auto format = requested;
    if (FAILED(frame->Initialize(options.Get())) || FAILED(frame->SetSize(width, height)) ||
        FAILED(frame->SetPixelFormat(&format)) || format != requested ||
        FAILED(frame->WriteSource(source.Get(), nullptr)) || FAILED(frame->Commit()) || FAILED(encoder->Commit())) return 0;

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

} // namespace

int32_t craEncodeImagePNG(const uint8_t *rgba, uint32_t width, uint32_t height, uint32_t stride,
                          uint8_t **bytes, uint32_t *size) {
    return encodeImage(rgba, width, height, stride, GUID_WICPixelFormat32bppPRGBA, GUID_ContainerFormatPng, 0, bytes, size);
}

int32_t craEncodeImageBGRA(const uint8_t *pixels, uint32_t width, uint32_t height, int32_t jpeg,
                           float quality, uint8_t **bytes, uint32_t *size) {
    if (!bitmapSize(width, height) || !(quality >= 0 && quality <= 1)) return 0;
    return encodeImage(pixels, width, height, width * 4, GUID_WICPixelFormat32bppPBGRA,
                       jpeg ? GUID_ContainerFormatJpeg : GUID_ContainerFormatPng,
                       quality, bytes, size);
}

int32_t craEncodeImageTIFF(const uint8_t *pixels, uint32_t width, uint32_t height, uint8_t **bytes, uint32_t *size) {
    if (!bitmapSize(width, height)) return 0;
    return encodeImage(pixels, width, height, width * 4, GUID_WICPixelFormat32bppPBGRA, GUID_ContainerFormatTiff,
                       0, bytes, size);
}

void craFreeImageBuffer(void *buffer) { CoTaskMemFree(buffer); }
