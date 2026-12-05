#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>
#include <memory>
#include <vector>
#include "include/CraGraphics.h"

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

struct Layer {
    std::unique_ptr<Bitmap> bitmap;
    REAL alpha;
    bool clear;
};
} // namespace

struct CraGraphicsCanvas {
    HDC dc;
    int x, y, width, height;
    std::vector<Layer> layers;
    std::unique_ptr<Graphics> drawing;

    bool newLayer(REAL alpha, bool clear) {
        auto bitmap = std::make_unique<Bitmap>(width, height, PixelFormat32bppPARGB);
        if (bitmap->GetLastStatus() != Ok) return false;
        {
            Graphics graphics(bitmap.get());
            if (graphics.Clear(Color(0, 0, 0, 0)) != Ok) return false;
        }
        layers.push_back({std::move(bitmap), alpha, clear});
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

bool strokePath(CraGraphicsCanvas &canvas, GraphicsPath &path, const CraGraphicsStyle &style, Color color) {
    const auto &t = style.transform;
    auto &graphics = *canvas.drawing;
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
                         REAL(t.tx - canvas.x), REAL(t.ty - canvas.y));
        if (inverse.Invert() != Ok || path.Transform(&inverse) != Ok || graphics.SetTransform(&transform) != Ok)
            return false;
    }
    return graphics.DrawPath(&pen, &path) == Ok;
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
    return bitmap.UnlockBits(&data) == Ok;
}

void craGraphicsDestroy(CraGraphicsCanvas *canvas) { delete canvas; }

int craGraphicsFinish(CraGraphicsCanvas *canvas) {
    if (!canvas || !canvas->dc || canvas->layers.size() != 1 || canvas->drawing) return 0;
    Graphics graphics(canvas->dc);
    configure(graphics);
    return blend(graphics, *canvas->layers.back().bitmap,
                 Rect(canvas->x, canvas->y, canvas->width, canvas->height), 1);
}

int craGraphicsBeginLayer(CraGraphicsCanvas *canvas, double alpha, int clear) {
    if (!canvas || canvas->drawing || !std::isfinite(alpha) || canvas->layers.size() >= 32) return 0;
    try {
        return canvas->newLayer(REAL(std::clamp(alpha, 0.0, 1.0)), clear != 0);
    } catch (...) {
        return 0;
    }
}

int craGraphicsEndLayer(CraGraphicsCanvas *canvas) {
    if (!canvas || canvas->drawing || canvas->layers.size() <= 1) return 0;
    auto layer = std::move(canvas->layers.back());
    canvas->layers.pop_back();
    if (layer.alpha == 0) return 1;

    // Both surfaces are aligned, premultiplied rasters. Composite each pixel
    // once so no sampling or unpremultiplication alters a group's coverage.
    const Rect rect(0, 0, canvas->width, canvas->height);
    BitmapData src{}, dst{};
    if (layer.bitmap->LockBits(&rect, ImageLockModeRead, PixelFormat32bppPARGB, &src) != Ok) return 0;
    auto &target = *canvas->layers.back().bitmap;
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
    return sourceStatus == Ok && destinationStatus == Ok;
}

int craGraphicsBeginPath(CraGraphicsCanvas *canvas) {
    if (!canvas || canvas->drawing) return 0;
    try {
        auto graphics = std::make_unique<Graphics>(canvas->layers.back().bitmap.get());
        if (graphics->GetLastStatus() != Ok) return 0;
        configure(*graphics);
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
    auto &graphics = *canvas->drawing;
    if (style.clear) graphics.SetCompositingMode(CompositingModeSourceCopy);
    bool painted = true;
    if (path.GetPointCount() > 0) {
        if (style.mode != CraGraphicsStroke) {
            SolidBrush brush(Color(style.clear ? 0 : style.fill));
            painted = graphics.FillPath(&brush, &path) == Ok;
        }
        if (painted && style.mode != CraGraphicsFill && style.mode != CraGraphicsEvenOddFill) {
            painted = strokePath(*canvas, path, style, Color(style.clear ? 0 : style.stroke));
        }
    }
    canvas->drawing.reset();
    return painted;
}

int craGraphicsDrawBGRA(CraGraphicsCanvas *canvas, const void *pixels, int width, int height,
                        CraGraphicsTransform destination, double alpha, int32_t interpolation) {
    if (!canvas || !canvas->drawing) return 0;
    auto graphics = std::move(canvas->drawing);
    if (!pixels || width < 1 || height < 1 || width > 16777216 / height || !std::isfinite(alpha)) return 0;
    Bitmap source(width, height, width * 4, PixelFormat32bppPARGB,
                  const_cast<BYTE *>(static_cast<const BYTE *>(pixels)));
    if (source.GetLastStatus() != Ok) return 0;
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
    if (attributes.SetColorMatrix(&matrix) != Ok) return 0;
    InterpolationMode sampling = InterpolationModeNearestNeighbor;
    switch (interpolation) {
        case 2: sampling = InterpolationModeBilinear; break;
        case 3: sampling = InterpolationModeHighQualityBilinear; break;
        case 4: sampling = InterpolationModeHighQualityBicubic; break;
    }
    if (graphics->SetInterpolationMode(sampling) != Ok || attributes.SetWrapMode(WrapModeTileFlipXY) != Ok) return 0;
    return graphics->DrawImage(&source, points, 3, 0, 0, REAL(width), REAL(height), UnitPixel, &attributes) == Ok;
}
