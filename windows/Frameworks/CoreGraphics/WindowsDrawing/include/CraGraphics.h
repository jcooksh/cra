#ifndef CRA_GRAPHICS_H
#define CRA_GRAPHICS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraGraphicsCanvas CraGraphicsCanvas;
typedef enum { CraGraphicsMove, CraGraphicsLine, CraGraphicsQuad, CraGraphicsCubic, CraGraphicsClose } CraGraphicsVerb;
typedef struct {
    CraGraphicsVerb verb;
    double x1, y1, x2, y2, x3, y3;
} CraGraphicsElement;
typedef enum { CraGraphicsFill, CraGraphicsEvenOddFill, CraGraphicsStroke,
               CraGraphicsFillStroke, CraGraphicsEvenOddFillStroke } CraGraphicsPaintMode;
typedef enum { CraGraphicsButt, CraGraphicsRoundCap, CraGraphicsSquare } CraGraphicsLineCap;
typedef enum { CraGraphicsMiter, CraGraphicsRoundJoin, CraGraphicsBevel } CraGraphicsLineJoin;
typedef struct { double a, b, c, d, tx, ty; } CraGraphicsTransform;
typedef struct {
    double offsetX, offsetY, blur;
    uint32_t color;
    int32_t projectsSourceOnly;
} CraGraphicsShadow;
typedef struct {
    CraGraphicsTransform transform;
    CraGraphicsShadow shadow;
    uint32_t fill, stroke;
    double width;
    CraGraphicsLineCap cap;
    CraGraphicsLineJoin join;
    CraGraphicsPaintMode mode;
    int clear;
} CraGraphicsStyle;

typedef struct { int red, green, blue, alpha, opaque; } CraGraphicsPixelOrder;

int craGraphicsGaussianBlurBGRA(void *pixels, int width, int height, double sigma, int opaque);
CraGraphicsCanvas *craGraphicsCreateBitmap(int width, int height);
int craGraphicsTransferBitmap(CraGraphicsCanvas *canvas, void *pixels, int stride,
                             CraGraphicsPixelOrder order, int intoCanvas);
CraGraphicsCanvas *craGraphicsCreate(void *dc, double x, double y, double width, double height);
void craGraphicsDestroy(CraGraphicsCanvas *canvas);
int craGraphicsFinish(CraGraphicsCanvas *canvas, int inDeviceColorSpace);
int craGraphicsBeginLayer(CraGraphicsCanvas *canvas, double alpha, int clear);
int craGraphicsEndLayer(CraGraphicsCanvas *canvas);
int craGraphicsBeginPath(CraGraphicsCanvas *canvas);
int craGraphicsIntersectClip(CraGraphicsCanvas *canvas, const CraGraphicsElement *elements, int count, int evenOdd);
int craGraphicsDrawPath(CraGraphicsCanvas *canvas, const CraGraphicsElement *elements, int count,
                        CraGraphicsStyle style);
int craGraphicsDrawBGRA(CraGraphicsCanvas *canvas, const void *pixels, int width, int height,
                        CraGraphicsTransform destination, double alpha, int32_t interpolation,
                        CraGraphicsShadow shadow);

#ifdef __cplusplus
}
#endif
#endif
