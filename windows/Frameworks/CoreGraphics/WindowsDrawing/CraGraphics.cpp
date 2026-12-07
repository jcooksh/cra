#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <list>
#include <limits>
#include <memory>
#include <optional>
#include <vector>
#include "include/CraGraphics.h"
#include "GaussianBlur.h"

using namespace Gdiplus;

namespace {
class GraphicsSession {
    ULONG_PTR token = 0;

public:
    GraphicsSession() {
        GdiplusStartupInput options;
        if (GdiplusStartup(&token, &options, nullptr) != Ok) token = 0;
    }
    ~GraphicsSession() { if (token) GdiplusShutdown(token); }
    explicit operator bool() const { return token != 0; }
};

class PathBuilder {
    GraphicsPath &path;
    PointF point{}, subpath{};
    bool hasPoint = false;

    static PointF at(double x, double y) { return PointF(REAL(x), REAL(y)); }

public:
    explicit PathBuilder(GraphicsPath &path) : path(path) {}

    bool add(const CraGraphicsElement &e) {
        const auto p = at(e.x1, e.y1);
        if (e.verb == CraGraphicsMove) {
            path.StartFigure();
            point = subpath = p;
            hasPoint = true;
            return true;
        }
        if (!hasPoint) return false;
        switch (e.verb) {
            case CraGraphicsLine: {
                if (path.AddLine(point, p) != Ok) return false;
                point = p;
                return true;
            }
            case CraGraphicsQuad: {
                const auto to = at(e.x2, e.y2);
                const auto c1 = PointF(point.X + (p.X - point.X) * (2.0f / 3), point.Y + (p.Y - point.Y) * (2.0f / 3));
                const auto c2 = PointF(to.X + (p.X - to.X) * (2.0f / 3), to.Y + (p.Y - to.Y) * (2.0f / 3));
                if (path.AddBezier(point, c1, c2, to) != Ok) return false;
                point = to;
                return true;
            }
            case CraGraphicsCubic: {
                const auto to = at(e.x3, e.y3);
                if (path.AddBezier(point, p, at(e.x2, e.y2), to) != Ok) return false;
                point = to;
                return true;
            }
            case CraGraphicsClose:
                if (path.CloseFigure() != Ok) return false;
                point = subpath;
                return true;
            default:
                return false;
        }
    }
};

bool buildPath(GraphicsPath &path, const CraGraphicsElement *elements, int count) {
    if (count < 0 || (count > 0 && !elements)) return false;
    PathBuilder builder(path);
    for (int index = 0; index < count; ++index) {
        if (!builder.add(elements[index])) return false;
    }
    return true;
}

void configure(Graphics &graphics) {
    graphics.SetPageUnit(UnitPixel);
    graphics.SetPixelOffsetMode(PixelOffsetModeHalf);
    graphics.SetSmoothingMode(SmoothingModeAntiAlias);
    graphics.SetCompositingQuality(CompositingQualityHighQuality);
}

LineCap lineCap(CraGraphicsLineCap cap) {
    switch (cap) {
        case CraGraphicsRoundCap: return LineCapRound;
        case CraGraphicsSquare: return LineCapSquare;
        default: return LineCapFlat;
    }
}

LineJoin lineJoin(CraGraphicsLineJoin join) {
    switch (join) {
        case CraGraphicsRoundJoin: return LineJoinRound;
        case CraGraphicsBevel: return LineJoinBevel;
        default: return LineJoinMiter;
    }
}

enum class RasterKind { Image, Path };

struct RasterKey {
    int x, y, width, height;
    RasterKind kind;
    std::array<double, 17> parameters;
    std::vector<BYTE> clip;

    bool operator==(const RasterKey &other) const {
        return x == other.x && y == other.y && width == other.width && height == other.height &&
            kind == other.kind && parameters == other.parameters && clip == other.clip;
    }
};

struct Raster {
    RasterKey key;
    std::vector<BYTE> source, rendered;
    std::vector<BYTE> background, composited;
    std::vector<BYTE> destinationClip;
    HDC destination = nullptr;
    HGDIOBJ destinationBitmap = nullptr;
    bool deviceSpace = false;
    size_t byteCount() const { return source.size() + rendered.size() * 3 + key.clip.size() + 8192 + sizeof(RECT); }
};

struct Layer {
    std::unique_ptr<BYTE[]> retainedPixels;
    std::unique_ptr<Bitmap> bitmap;
    REAL alpha;
    bool clear;
    bool empty = true;
};
} // namespace

struct CraGraphicsCanvas {
    HDC dc;
    int x, y, width, height;
    std::vector<Layer> layers;
    std::unique_ptr<Graphics> drawing;
    std::shared_ptr<Raster> raster;

    bool newLayer(REAL alpha, bool clear) {
        auto bitmap = std::make_unique<Bitmap>(width, height, PixelFormat32bppPARGB);
        if (bitmap->GetLastStatus() != Ok) return false;
        {
            Graphics graphics(bitmap.get());
            if (graphics.Clear(Color(0, 0, 0, 0)) != Ok) return false;
        }
        layers.push_back({nullptr, std::move(bitmap), alpha, clear});
        return true;
    }
};

namespace {
std::unique_ptr<CraGraphicsCanvas> makeCanvas(HDC dc, int x, int y, int width, int height) {
    static GraphicsSession session;
    constexpr int64_t maxPixels = 16 * 1024 * 1024;
    if (!session || width <= 0 || height <= 0 || int64_t(width) * height > maxPixels) return nullptr;
    auto canvas = std::make_unique<CraGraphicsCanvas>();
    canvas->dc = dc;
    canvas->x = x;
    canvas->y = y;
    canvas->width = width;
    canvas->height = height;
    if (!canvas->newLayer(1, false)) return nullptr;
    return canvas;
}

bool coordinate(double value) {
    return std::isfinite(value) && value > std::numeric_limits<int>::min() && value < std::numeric_limits<int>::max();
}

bool blend(Graphics &graphics, Bitmap &source, Rect rect, REAL alpha) {
    if (alpha <= 0) return true;
    ColorMatrix matrix{};
    matrix.m[0][0] = matrix.m[1][1] = matrix.m[2][2] = matrix.m[4][4] = 1.0f;
    matrix.m[3][3] = alpha;
    ImageAttributes attrs;
    if (attrs.SetColorMatrix(&matrix) != Ok) return false;
    graphics.SetInterpolationMode(InterpolationModeNearestNeighbor);
    return graphics.DrawImage(&source, rect, 0, 0, rect.Width, rect.Height, UnitPixel, &attrs) == Ok;
}

bool strokePath(Graphics &graphics, GraphicsPath &path, const CraGraphicsStyle &style, Color color,
                double originX, double originY) {
    const auto &t = style.transform;
    const auto cap = lineCap(style.cap);
    Pen pen(color, REAL(style.width == 0 ? 1 : style.width));
    pen.SetStartCap(cap);
    pen.SetEndCap(cap);
    pen.SetLineJoin(lineJoin(style.join));
    if (style.width > 0) {
        // Path points have already passed through the context transform. Stroke in
        // current user space so rotation, nonuniform scales and shears affect the pen.
        Matrix inverse(REAL(t.a), REAL(t.b), REAL(t.c), REAL(t.d), REAL(t.tx), REAL(t.ty));
        if (!inverse.IsInvertible()) return true;
        Matrix transform(REAL(t.a), REAL(t.b), REAL(t.c), REAL(t.d),
                         REAL(t.tx - originX), REAL(t.ty - originY));
        if (inverse.Invert() != Ok || path.Transform(&inverse) != Ok || graphics.SetTransform(&transform) != Ok)
            return false;
    }
    return graphics.DrawPath(&pen, &path) == Ok;
}

bool paintPath(Graphics &graphics, GraphicsPath &path, const CraGraphicsStyle &style, double originX, double originY) {
    if (!path.GetPointCount()) return true;
    if (style.clear) graphics.SetCompositingMode(CompositingModeSourceCopy);
    if (style.mode != CraGraphicsStroke) {
        SolidBrush brush(Color(style.clear ? 0 : style.fill));
        if (graphics.FillPath(&brush, &path) != Ok) return false;
    }
    return style.mode == CraGraphicsFill || style.mode == CraGraphicsEvenOddFill ||
        strokePath(graphics, path, style, Color(style.clear ? 0 : style.stroke), originX, originY);
}

bool paintImage(Graphics &graphics, const void *pixels, int width, int height, const CraGraphicsTransform &destination,
                double alpha, int32_t interpolation) {
    Bitmap source(width, height, width * 4, PixelFormat32bppPARGB,
                  const_cast<BYTE *>(static_cast<const BYTE *>(pixels)));
    if (source.GetLastStatus() != Ok) return false;
    const auto &t = destination;
    const PointF points[] = {
        PointF(REAL(t.tx), REAL(t.ty)),
        PointF(REAL(t.tx + t.a), REAL(t.ty + t.b)),
        PointF(REAL(t.tx + t.c), REAL(t.ty + t.d))
    };
    ColorMatrix matrix{};
    matrix.m[0][0] = matrix.m[1][1] = matrix.m[2][2] = matrix.m[4][4] = 1.0f;
    matrix.m[3][3] = REAL(std::clamp(alpha, 0.0, 1.0));
    ImageAttributes attributes;
    if (attributes.SetColorMatrix(&matrix) != Ok) return false;
    InterpolationMode sampling = InterpolationModeNearestNeighbor;
    switch (interpolation) {
        case 2: sampling = InterpolationModeBilinear; break;
        case 3: sampling = InterpolationModeHighQualityBilinear; break;
        case 4: sampling = InterpolationModeHighQualityBicubic; break;
    }
    if (graphics.SetInterpolationMode(sampling) != Ok || attributes.SetWrapMode(WrapModeTileFlipXY) != Ok) return false;
    return graphics.DrawImage(&source, points, 3, 0, 0, REAL(width), REAL(height), UnitPixel, &attributes) == Ok;
}

bool canCacheRaster(const CraGraphicsCanvas &canvas) {
    return canvas.dc && canvas.layers.back().empty && size_t(canvas.width) * canvas.height * 4 >= 1024 * 1024;
}

// Cache the actual GDI+ output on an empty layer, keeping the same renderer
// on misses. A subsequent draw invalidates reuse of the finished composite.
struct RasterCache {
    std::list<std::shared_ptr<Raster>> entries;
    size_t bytes = 0;
};

RasterCache &rasterCache() {
    static thread_local RasterCache cache;
    return cache;
}

template <typename Paint>
std::optional<bool> paintCachedRaster(CraGraphicsCanvas &canvas, std::unique_ptr<Graphics> &graphics,
                                      RasterKind kind, std::array<double, 17> parameters,
                                      const void *source, size_t sourceBytes, Paint paint) {
    constexpr size_t capacity = 192 * 1024 * 1024;
    auto &cache = rasterCache();
    auto &entries = cache.entries;
    auto &layer = canvas.layers.back();
    const size_t rasterBytes = size_t(canvas.width) * canvas.height * 4;
    if (rasterBytes * 3 + sourceBytes + 8192 + sizeof(RECT) > capacity) return std::nullopt;
    try {
        Region clip;
        if (graphics->GetClip(&clip) != Ok) return std::nullopt;
        const UINT size = clip.GetDataSize();
        if (!size || size > 4096 || rasterBytes * 3 + sourceBytes + size + 8192 + sizeof(RECT) > capacity) return std::nullopt;
        RasterKey key{canvas.x, canvas.y, canvas.width, canvas.height, kind, parameters, std::vector<BYTE>(size)};
        UINT written = 0;
        if (clip.GetData(key.clip.data(), size, &written) != Ok || written != size) return std::nullopt;
        for (auto found = entries.begin(); found != entries.end(); ++found) {
            auto &entry = **found;
            if (!(entry.key == key) || entry.source.size() != sourceBytes ||
                std::memcmp(entry.source.data(), source, sourceBytes) != 0) continue;
            auto copy = std::unique_ptr<BYTE[]>(new BYTE[rasterBytes]);
            std::memcpy(copy.get(), entry.rendered.data(), rasterBytes);
            auto bitmap = std::make_unique<Bitmap>(canvas.width, canvas.height, canvas.width * 4,
                                                   PixelFormat32bppPARGB, copy.get());
            if (bitmap->GetLastStatus() != Ok) return std::nullopt;
            graphics.reset();
            layer.bitmap = std::move(bitmap);
            layer.retainedPixels = std::move(copy);
            layer.empty = false;
            canvas.raster = *found;
            entries.splice(entries.begin(), entries, found);
            return true;
        }
        auto entry = std::make_shared<Raster>();
        entry->key = std::move(key);
        entry->source.resize(sourceBytes);
        entry->rendered.resize(rasterBytes);
        std::memcpy(entry->source.data(), source, sourceBytes);
        if (!paint(*graphics)) return false;
        layer.empty = false;
        graphics.reset();
        const Rect bounds(0, 0, canvas.width, canvas.height);
        BitmapData data{};
        auto &bitmap = *layer.bitmap;
        if (bitmap.LockBits(&bounds, ImageLockModeRead, PixelFormat32bppPARGB, &data) != Ok) return true;
        const size_t stride = size_t(canvas.width) * 4;
        for (int row = 0; row < canvas.height; ++row) {
            const auto *from = static_cast<const BYTE *>(data.Scan0) + std::ptrdiff_t(row) * data.Stride;
            std::memcpy(entry->rendered.data() + size_t(row) * stride, from, stride);
        }
        if (bitmap.UnlockBits(&data) != Ok) return true;
        while (!entries.empty() && cache.bytes + entry->byteCount() > capacity) {
            cache.bytes -= entries.back()->byteCount();
            entries.pop_back();
        }
        entries.push_front(entry);
        cache.bytes += entry->byteCount();
        canvas.raster = std::move(entry);
        return true;
    } catch (...) {
        // A cache allocation can fail before drawing or after a valid draw.
        if (!graphics) return true;
        return std::nullopt;
    }
}

bool present(CraGraphicsCanvas &canvas, bool deviceSpace) {
    Graphics graphics(canvas.dc);
    configure(graphics);
    if (deviceSpace && graphics.SetCompositingQuality(CompositingQualityAssumeLinear) != Ok) return false;
    return blend(graphics, *canvas.layers.back().bitmap, Rect(canvas.x, canvas.y, canvas.width, canvas.height), 1);
}

struct PixelCapture {
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ previous = nullptr;
    void *pixels = nullptr;

    PixelCapture(HDC target, int width, int height) {
        dc = CreateCompatibleDC(target);
        if (!dc) return;
        BITMAPINFO format{};
        format.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        format.bmiHeader.biWidth = width;
        format.bmiHeader.biHeight = -height;
        format.bmiHeader.biPlanes = 1;
        format.bmiHeader.biBitCount = 32;
        bitmap = CreateDIBSection(target, &format, DIB_RGB_COLORS, &pixels, nullptr, 0);
        if (bitmap) {
            const auto old = SelectObject(dc, bitmap);
            if (old != HGDI_ERROR) previous = old;
        }
    }
    ~PixelCapture() {
        if (previous) SelectObject(dc, previous);
        if (bitmap) DeleteObject(bitmap);
        if (dc) DeleteDC(dc);
    }
    explicit operator bool() const { return previous && pixels; }
};

std::optional<bool> presentCached(CraGraphicsCanvas &canvas, bool deviceSpace) {
    if (!canvas.raster || GetObjectType(canvas.dc) != OBJ_MEMDC || GetMapMode(canvas.dc) != MM_TEXT ||
        GetGraphicsMode(canvas.dc) != GM_COMPATIBLE || GetLayout(canvas.dc) != 0 ||
        GetDeviceCaps(canvas.dc, BITSPIXEL) != 32) return std::nullopt;
    POINT window{}, viewport{};
    if (!GetWindowOrgEx(canvas.dc, &window) || !GetViewportOrgEx(canvas.dc, &viewport) ||
        window.x || window.y || viewport.x || viewport.y) return std::nullopt;
    RECT clip{};
    const int regionType = GetClipBox(canvas.dc, &clip);
    if (regionType != SIMPLEREGION && regionType != COMPLEXREGION) return std::nullopt;
    const auto target = GetCurrentObject(canvas.dc, OBJ_BITMAP);
    BITMAP geometry{};
    if (!target || !GetObjectW(target, sizeof(geometry), &geometry) || canvas.x < 0 || canvas.y < 0 ||
        int64_t(canvas.x) + canvas.width > geometry.bmWidth ||
        int64_t(canvas.y) + canvas.height > geometry.bmHeight) return std::nullopt;

    // A partially clipped blend can also be replayed when the native clip
    // is identical. BitBlt applies the current clip on the destination only.
    std::vector<BYTE> destinationClip;
    if (regionType == COMPLEXREGION || clip.left > canvas.x || clip.top > canvas.y ||
        clip.right < canvas.x + canvas.width || clip.bottom < canvas.y + canvas.height) {
        const auto region = CreateRectRgn(0, 0, 0, 0);
        if (!region) return std::nullopt;
        const DWORD size = GetClipRgn(canvas.dc, region) == 1 ? GetRegionData(region, 0, nullptr) : 0;
        bool captured = false;
        if (size && size <= 8192) {
            try {
                destinationClip.resize(sizeof(clip) + size);
                std::memcpy(destinationClip.data(), &clip, sizeof(clip));
                captured = GetRegionData(region, size,
                    reinterpret_cast<RGNDATA *>(destinationClip.data() + sizeof(clip))) == size;
            } catch (...) {
                // Fall back to native compositing if the clip cannot be saved.
            }
        }
        DeleteObject(region);
        if (!captured) return std::nullopt;
    }
    PixelCapture capture(canvas.dc, canvas.width, canvas.height);
    const auto read = [&] {
        return BitBlt(capture.dc, 0, 0, canvas.width, canvas.height, canvas.dc, canvas.x, canvas.y, SRCCOPY) &&
            GdiFlush();
    };
    if (!capture || !read()) return std::nullopt;
    auto &cache = *canvas.raster;
    const auto bytes = cache.rendered.size();
    if (cache.destination == canvas.dc && cache.destinationBitmap == target && cache.deviceSpace == deviceSpace &&
        cache.destinationClip == destinationClip &&
        cache.background.size() == bytes && cache.composited.size() == bytes &&
        std::memcmp(capture.pixels, cache.background.data(), bytes) == 0) {
        std::memcpy(capture.pixels, cache.composited.data(), bytes);
        if (BitBlt(canvas.dc, canvas.x, canvas.y, canvas.width, canvas.height, capture.dc, 0, 0, SRCCOPY)) {
            GdiFlush();
            return true;
        }
        return std::nullopt;
    }
    try {
        cache.background.resize(bytes);
        cache.composited.resize(bytes);
    } catch (...) {
        return std::nullopt;
    }
    cache.destination = nullptr;
    std::memcpy(cache.background.data(), capture.pixels, bytes);
    if (!present(canvas, deviceSpace)) return false;
    if (read()) {
        std::memcpy(cache.composited.data(), capture.pixels, bytes);
        cache.destinationClip = std::move(destinationClip);
        cache.destination = canvas.dc;
        cache.destinationBitmap = target;
        cache.deviceSpace = deviceSpace;
    }
    return true;
}

// Project in base space and composite before the source, as in WinObjC's
// CRenderOpEffectShadow in Frameworks/CoreGraphics/CGContext.mm (MIT).
// The visible clip applies to the projection; it must not remove an offscreen
// source whose shifted shadow reaches the destination.
template <typename Draw>
bool paintShadow(CraGraphicsCanvas &canvas, Graphics &graphics, const CraGraphicsShadow &shadow,
                 const RectF &source, Draw draw) {
    const BYTE shadowAlpha = BYTE(shadow.color >> 24);
    if (!shadowAlpha) return true;
    try {
        // The shared Windows blur kernel is bounded to 64 device pixels.
        const auto kernel = cra::blur::gaussianKernel(float(std::clamp(shadow.blur, 0.0, 64.0)));
        const int margin = int(kernel.size() / 2) + 2;
        const double projectedLeft = source.X + shadow.offsetX;
        const double projectedTop = source.Y + shadow.offsetY;
        const double left = std::max<double>(canvas.x, std::floor(projectedLeft) - margin);
        const double top = std::max<double>(canvas.y, std::floor(projectedTop) - margin);
        const double right = std::min(double(canvas.x) + canvas.width, std::ceil(projectedLeft + source.Width) + margin);
        const double bottom = std::min(double(canvas.y) + canvas.height, std::ceil(projectedTop + source.Height) + margin);
        if (!(left < right && top < bottom)) return true;
        const double width = right - left + 2 * margin;
        const double height = bottom - top + 2 * margin;
        if (!coordinate(width) || !coordinate(height) || width * height > 16777216) return true;
        const int w = int(width), h = int(height);
        const double tileX = left - margin;
        const double tileY = top - margin;
        const double originX = tileX - shadow.offsetX;
        const double originY = tileY - shadow.offsetY;
        Bitmap mask(w, h, PixelFormat32bppPARGB);
        if (mask.GetLastStatus() != Ok) return false;
        {
            Graphics maskGraphics(&mask);
            configure(maskGraphics);
            if (maskGraphics.Clear(Color(0, 0, 0, 0)) != Ok ||
                maskGraphics.TranslateTransform(-REAL(originX), -REAL(originY)) != Ok ||
                !draw(maskGraphics, originX, originY)) return false;
        }
        const Rect rect(0, 0, w, h);
        BitmapData bits{};
        std::vector<float> alpha(size_t(w) * h);
        std::vector<float> temporary(alpha.size());
        if (mask.LockBits(&rect, ImageLockModeRead, PixelFormat32bppPARGB, &bits) != Ok) return false;
        for (int y = 0; y < h; ++y) {
            const auto *row = static_cast<const BYTE *>(bits.Scan0) + std::ptrdiff_t(y) * bits.Stride;
            for (int x = 0; x < w; ++x) alpha[size_t(y) * w + x] = row[x * 4 + 3];
        }
        if (mask.UnlockBits(&bits) != Ok) return false;
        if (kernel.size() > 1) {
            cra::blur::transposeRows<1>(alpha.data(), temporary.data(), w, h, kernel, true);
            cra::blur::transposeRows<1>(temporary.data(), alpha.data(), h, w, kernel, true);
        }
        std::vector<BYTE> pixels(alpha.size() * 4);
        const Color color(shadow.color);
        for (size_t i = 0; i < alpha.size(); ++i) {
            const int opacity = int(std::lround(alpha[i] * shadowAlpha / 255));
            pixels[i * 4] = BYTE((color.GetBlue() * opacity + 127) / 255);
            pixels[i * 4 + 1] = BYTE((color.GetGreen() * opacity + 127) / 255);
            pixels[i * 4 + 2] = BYTE((color.GetRed() * opacity + 127) / 255);
            pixels[i * 4 + 3] = BYTE(opacity);
        }
        return paintImage(graphics, pixels.data(), w, h, {width, 0, 0, height, tileX, tileY}, 1, 0);
    } catch (...) {
        return false;
    }
}
} // namespace

CraGraphicsCanvas *craGraphicsCreate(void *dc, double x, double y, double width, double height) {
    if (!dc || width <= 0 || height <= 0 ||
        !coordinate(x) || !coordinate(y) || !coordinate(x + width) || !coordinate(y + height)) return nullptr;
    const double left = std::floor(x), top = std::floor(y);
    const double pixelWidth = std::ceil(x + width) - left;
    const double pixelHeight = std::ceil(y + height) - top;
    if (!coordinate(pixelWidth) || !coordinate(pixelHeight)) return nullptr;
    try {
        return makeCanvas(static_cast<HDC>(dc), int(left), int(top), int(pixelWidth), int(pixelHeight)).release();
    } catch (...) {
        return nullptr;
    }
}

int craGraphicsGaussianBlurBGRA(void *pixels, int width, int height, double sigma, int opaque) {
    if (!pixels || width <= 0 || height <= 0 || width > 4'194'304 / height ||
        !std::isfinite(sigma) || sigma <= 0 || sigma > 64) return 0;
    const auto kernel = cra::blur::gaussianKernel(static_cast<float>(sigma));
    const size_t count = static_cast<size_t>(width) * height * 4;
    auto *bytes = static_cast<unsigned char *>(pixels);
    std::vector<float> first(bytes, bytes + count);
    if (opaque) {
        for (size_t index = 0; index < count; index += 4) {
            const float alpha = first[index + 3];
            const float unpremultiply = alpha > 0 ? 255 / alpha : 0;
            for (size_t channel = 0; channel < 3; ++channel) first[index + channel] *= unpremultiply;
            first[index + 3] = 255;
        }
    }
    std::vector<float> second(count);
    cra::blur::transposeRows<4>(first.data(), second.data(), width, height, kernel, !opaque);
    cra::blur::transposeRows<4>(second.data(), first.data(), height, width, kernel, !opaque);
    for (size_t index = 0; index < count; ++index) {
        bytes[index] = static_cast<unsigned char>(std::lround(std::clamp(first[index], 0.0f, 255.0f)));
    }
    return 1;
}

CraGraphicsCanvas *craGraphicsCreateBitmap(int width, int height) {
    try {
        return makeCanvas(nullptr, 0, 0, width, height).release();
    } catch (...) {
        return nullptr;
    }
}

int craGraphicsTransferBitmap(CraGraphicsCanvas *canvas, void *pixels, int stride,
                             CraGraphicsPixelOrder order, int intoCanvas) {
    const auto channel = [](int index) { return index >= 0 && index < 4; };
    if (!canvas || canvas->dc || canvas->drawing || !pixels || stride < canvas->width * 4 ||
        !channel(order.red) || !channel(order.green) || !channel(order.blue) || !channel(order.alpha)) return 0;
    const Rect rect(0, 0, canvas->width, canvas->height);
    auto &bitmap = *canvas->layers.front().bitmap;
    BitmapData data{};
    if (bitmap.LockBits(&rect, intoCanvas ? ImageLockModeWrite : ImageLockModeRead,
                        PixelFormat32bppPARGB, &data) != Ok) return 0;
    for (int y = 0; y < rect.Height; ++y) {
        auto *native = static_cast<BYTE *>(data.Scan0) + std::ptrdiff_t(y) * data.Stride;
        auto *buffer = static_cast<BYTE *>(pixels) + std::ptrdiff_t(y) * stride;
        for (int x = 0; x < rect.Width; ++x, native += 4, buffer += 4) {
            if (intoCanvas) {
                native[0] = buffer[order.blue];
                native[1] = buffer[order.green];
                native[2] = buffer[order.red];
                native[3] = order.opaque ? 255 : buffer[order.alpha];
            } else {
                buffer[order.red] = native[2];
                buffer[order.green] = native[1];
                buffer[order.blue] = native[0];
                buffer[order.alpha] = order.opaque ? 255 : native[3];
            }
        }
    }
    const bool transferred = bitmap.UnlockBits(&data) == Ok;
    if (transferred && intoCanvas) canvas->layers.front().empty = false;
    return transferred;
}

void craGraphicsDestroy(CraGraphicsCanvas *canvas) { delete canvas; }

int craGraphicsFinish(CraGraphicsCanvas *canvas, int inDeviceColorSpace) {
    if (!canvas || !canvas->dc || canvas->layers.size() != 1 || canvas->drawing) return 0;
    if (canvas->layers.back().empty) return 1;
    if (auto cached = presentCached(*canvas, inDeviceColorSpace != 0)) return *cached;
    return present(*canvas, inDeviceColorSpace != 0);
}

int craGraphicsBeginLayer(CraGraphicsCanvas *canvas, double alpha, int clear) {
    if (!canvas || canvas->drawing || !std::isfinite(alpha) || canvas->layers.size() >= 32) return 0;
    canvas->raster.reset();
    try {
        return canvas->newLayer(REAL(std::clamp(alpha, 0.0, 1.0)), clear != 0);
    } catch (...) {
        return 0;
    }
}

int craGraphicsEndLayer(CraGraphicsCanvas *canvas) {
    if (!canvas || canvas->drawing || canvas->layers.size() <= 1) return 0;
    canvas->raster.reset();
    auto layer = std::move(canvas->layers.back());
    canvas->layers.pop_back();
    if (layer.alpha == 0) return 1;

    // Both surfaces are aligned, premultiplied rasters. Composite each pixel
    // once so no sampling or unpremultiplication alters a group's coverage.
    const Rect rect(0, 0, canvas->width, canvas->height);
    BitmapData src{}, dst{};
    if (layer.bitmap->LockBits(&rect, ImageLockModeRead, PixelFormat32bppPARGB, &src) != Ok) return 0;
    auto &parent = canvas->layers.back();
    auto &target = *parent.bitmap;
    if (target.LockBits(&rect, ImageLockModeRead | ImageLockModeWrite, PixelFormat32bppPARGB, &dst) != Ok) {
        layer.bitmap->UnlockBits(&src);
        return 0;
    }
    for (int y = 0; y < rect.Height; ++y) {
        const auto *in = static_cast<const BYTE *>(src.Scan0) + std::ptrdiff_t(y) * src.Stride;
        auto *out = static_cast<BYTE *>(dst.Scan0) + std::ptrdiff_t(y) * dst.Stride;
        for (int x = 0; x < rect.Width; ++x, in += 4, out += 4) {
            if (!in[3]) continue;
            const float source = layer.clear ? 0 : layer.alpha;
            const float retained = 1 - float(in[3]) * layer.alpha / 255;
            for (int channel = 0; channel < 4; ++channel) {
                const float mixed = float(in[channel]) * source + float(out[channel]) * retained;
                out[channel] = BYTE(std::clamp(std::lround(mixed), 0L, 255L));
            }
        }
    }
    const auto sourceStatus = layer.bitmap->UnlockBits(&src);
    const auto destinationStatus = target.UnlockBits(&dst);
    parent.empty = parent.empty && layer.empty;
    return sourceStatus == Ok && destinationStatus == Ok;
}

int craGraphicsBeginPath(CraGraphicsCanvas *canvas) {
    if (!canvas || canvas->drawing) return 0;
    canvas->raster.reset();
    try {
        auto graphics = std::make_unique<Graphics>(canvas->layers.back().bitmap.get());
        if (graphics->GetLastStatus() != Ok) return 0;
        configure(*graphics);
        // A CGContext bitmap blends its stored color components. Native
        // window canvases retain their display-oriented gamma correction.
        if (!canvas->dc && graphics->SetCompositingQuality(CompositingQualityAssumeLinear) != Ok) return 0;
        if (graphics->TranslateTransform(-REAL(canvas->x), -REAL(canvas->y)) != Ok) return 0;
        canvas->drawing = std::move(graphics);
        return 1;
    } catch (...) {
        return 0;
    }
}

int craGraphicsIntersectClip(CraGraphicsCanvas *canvas, const CraGraphicsElement *elements, int count, int evenOdd) {
    if (!canvas || !canvas->drawing) return 0;
    GraphicsPath path(evenOdd ? FillModeAlternate : FillModeWinding);
    if (!buildPath(path, elements, count)) return 0;
    if (path.GetPointCount() == 0) return canvas->drawing->SetClip(Rect(0, 0, 0, 0), CombineModeIntersect) == Ok;
    return canvas->drawing->SetClip(&path, CombineModeIntersect) == Ok;
}

int craGraphicsDrawPath(CraGraphicsCanvas *canvas, const CraGraphicsElement *elements, int count,
                        CraGraphicsStyle style) {
    if (!canvas || !canvas->drawing) return 0;
    GraphicsPath path(style.mode == CraGraphicsEvenOddFill || style.mode == CraGraphicsEvenOddFillStroke
                      ? FillModeAlternate : FillModeWinding);
    if (!buildPath(path, elements, count)) return 0;
    auto graphics = std::move(canvas->drawing);
    const auto paint = [&](Graphics &target) {
        if (style.shadow.color >> 24 && path.GetPointCount()) {
            RectF bounds;
            if (path.GetBounds(&bounds) != Ok) return false;
            if (style.mode != CraGraphicsFill && style.mode != CraGraphicsEvenOddFill) {
                // Include transformed caps and miter joins in the mask's extent.
                const auto &t = style.transform;
                const double scale = std::hypot(t.a, t.b) + std::hypot(t.c, t.d);
                const REAL outset = REAL(std::max(1.0, style.width * scale * 5));
                bounds.Inflate(outset, outset);
            }
            if (!paintShadow(*canvas, target, style.shadow, bounds, [&](Graphics &mask, double x, double y) {
                std::unique_ptr<GraphicsPath> copy(path.Clone());
                return copy && paintPath(mask, *copy, style, x, y);
            })) return false;
        }
        return style.shadow.projectsSourceOnly || paintPath(target, path, style, canvas->x, canvas->y);
    };
    if (count > 0 && count <= 256 && canCacheRaster(*canvas)) {
        const auto &t = style.transform;
        const auto &shadow = style.shadow;
        const std::array<double, 17> parameters = {
            t.a, t.b, t.c, t.d, t.tx, t.ty, style.width, double(style.fill), double(style.stroke),
            double(style.cap), double(style.join), double(style.mode), double(style.clear),
            shadow.offsetX, shadow.offsetY, shadow.blur, double(shadow.color)
        };
        // Serialize fields instead of struct padding, including shadow-only mode.
        std::array<double, 1 + 7 * 256> commands;
        auto *out = commands.data();
        *out++ = double(shadow.projectsSourceOnly);
        for (int i = 0; i < count; ++i) {
            const auto &e = elements[i];
            for (double value : {double(e.verb), e.x1, e.y1, e.x2, e.y2, e.x3, e.y3}) *out++ = value;
        }
        if (auto reused = paintCachedRaster(*canvas, graphics, RasterKind::Path, parameters,
                                          commands.data(), sizeof(double) * (out - commands.data()), paint))
            return *reused;
    }
    if (path.GetPointCount()) canvas->layers.back().empty = false;
    return paint(*graphics);
}

int craGraphicsDrawBGRA(CraGraphicsCanvas *canvas, const void *pixels, int width, int height,
                        CraGraphicsTransform destination, double alpha, int32_t interpolation,
                        CraGraphicsShadow shadow) {
    if (!canvas || !canvas->drawing) return 0;
    auto graphics = std::move(canvas->drawing);
    if (!pixels || width < 1 || height < 1 || width > 16777216 / height || !std::isfinite(alpha)) return 0;
    if (!(shadow.color >> 24) && !shadow.projectsSourceOnly && alpha > 0 && canCacheRaster(*canvas)) {
        const auto &t = destination;
        const std::array<double, 17> parameters = {
            t.a, t.b, t.c, t.d, t.tx, t.ty, double(width), double(height), alpha, double(interpolation)
        };
        if (auto result = paintCachedRaster(*canvas, graphics, RasterKind::Image, parameters,
                                          pixels, size_t(width) * height * 4, [&](Graphics &target) {
            return paintImage(target, pixels, width, height, destination, alpha, interpolation);
        })) return *result;
    }
    canvas->layers.back().empty = false;
    if (shadow.color >> 24) {
        const auto &t = destination;
        const auto xs = std::minmax({t.tx, t.tx + t.a, t.tx + t.c, t.tx + t.a + t.c});
        const auto ys = std::minmax({t.ty, t.ty + t.b, t.ty + t.d, t.ty + t.b + t.d});
        const RectF bounds(REAL(xs.first), REAL(ys.first), REAL(xs.second - xs.first), REAL(ys.second - ys.first));
        if (!paintShadow(*canvas, *graphics, shadow, bounds, [&](Graphics &mask, double, double) {
            return paintImage(mask, pixels, width, height, destination, alpha, interpolation);
        })) return 0;
    }
    return shadow.projectsSourceOnly || paintImage(*graphics, pixels, width, height, destination, alpha, interpolation);
}
