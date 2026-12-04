#define NOMINMAX
#include <windows.h>
#include <gdiplus.h>
#include <algorithm>
#include "WinHost.h"

namespace {
class GraphicsSession {
    ULONG_PTR token = 0;
public:
    GraphicsSession() {
        Gdiplus::GdiplusStartupInput options;
        if (Gdiplus::GdiplusStartup(&token, &options, nullptr) != Gdiplus::Ok) token = 0;
    }
    ~GraphicsSession() { if (token) Gdiplus::GdiplusShutdown(token); }
    explicit operator bool() const { return token != 0; }
};

void roundedPath(Gdiplus::GraphicsPath &path, Gdiplus::RectF r, float radius) {
    float d = std::min(2 * radius, std::min(r.Width, r.Height));
    if (d <= 0) {
        path.AddRectangle(r);
        return;
    }
    path.AddArc(r.X, r.Y, d, d, 180, 90);
    path.AddArc(r.GetRight()-d, r.Y, d, d, 270, 90);
    path.AddArc(r.GetRight()-d, r.GetBottom()-d, d, d, 0, 90);
    path.AddArc(r.X, r.GetBottom()-d, d, d, 90, 90);
    path.CloseFigure();
}
}

void craPaintLayer(void *dc, CraRect rect, CraRect clip, double radius,
                   uint32_t fillARGB, uint32_t borderARGB, double borderWidth) {
    static GraphicsSession session;
    if (!session || !dc || rect.width <= 0 || rect.height <= 0 ||
        clip.width <= 0 || clip.height <= 0) return;
    Gdiplus::Graphics g(static_cast<HDC>(dc));
    g.SetPageUnit(Gdiplus::UnitPixel);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetClip(Gdiplus::RectF(float(clip.x), float(clip.y), float(clip.width), float(clip.height)));
    Gdiplus::RectF r(float(rect.x), float(rect.y), float(rect.width), float(rect.height));
    if (fillARGB >> 24) {
        Gdiplus::GraphicsPath path;
        roundedPath(path, r, float(radius));
        Gdiplus::SolidBrush fill{Gdiplus::Color(fillARGB)};
        g.FillPath(&fill, &path);
    }
    if (borderWidth > 0 && borderARGB >> 24) {
        float width = std::min(float(borderWidth), std::min(r.Width, r.Height));
        r.Inflate(-width/2, -width/2);
        Gdiplus::GraphicsPath path;
        roundedPath(path, r, std::max(0.0f, float(radius)-width/2));
        Gdiplus::Pen pen{Gdiplus::Color(borderARGB), width};
        g.DrawPath(&pen, &path);
    }
}
