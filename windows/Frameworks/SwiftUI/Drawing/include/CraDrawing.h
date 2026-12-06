#ifndef CRA_DRAWING_H
#define CRA_DRAWING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* dc is a Win32 HDC; path is UTF-16. A frame dimension of -1 uses the image size. */
int32_t craDrawImage(void *dc, const uint16_t *path, int32_t x, int32_t y, int32_t width, int32_t height,
                     int32_t resizable, int32_t interpolation);

/* Image buffers use top-down rows and are released with craFreeImageBuffer. */
typedef struct {
    uint8_t *pixels;
    uint32_t width;
    uint32_t height;
} CraImagePixels;

/* Loads one face directly from a private, absolute UTF-16 font file. */
typedef struct CraPrivateFont CraPrivateFont;
CraPrivateFont *craLoadPrivateFont(const uint16_t *path);
void craReleasePrivateFont(CraPrivateFont *font);
int32_t craRenderPrivateFontGlyph(CraPrivateFont *font, uint32_t scalar, uint32_t side,
                                 CraImagePixels *output);

int32_t craDecodeImageFile(const uint16_t *path, CraImagePixels *output);
int32_t craCopyWindowsIcon(void *icon, CraImagePixels *output);
int32_t craDecodeImageData(const uint8_t *bytes, uint32_t size, CraImagePixels *output);
/* Copies a borrowed HBITMAP, fitting it without enlargement or cropping. */
int32_t craCopyWindowsBitmap(void *bitmap, int32_t hasAlpha, uint32_t maxWidth, uint32_t maxHeight,
                             CraImagePixels *output);
/* Resamples and blurs premultiplied BGRA, keeping the source aspect ratio. */
int32_t craCreateBlurredImage(const uint8_t *pixels, uint32_t width, uint32_t height,
                              uint32_t targetWidth, float sigma, CraImagePixels *output);
int32_t craEncodeImagePNG(const uint8_t *rgba, uint32_t width, uint32_t height, uint32_t stride,
                          uint8_t **bytes, uint32_t *size);
/* Path or in-memory bytes, borrowed only for the duration of a WIC call. */
typedef struct CraWICInput {
    const uint16_t *path;
    const uint8_t *bytes;
    uint32_t byteCount;
} CraWICInput;

uint32_t craWICFrameCount(CraWICInput input);
int32_t craWICFrameSize(CraWICInput input, uint32_t index, uint32_t *width, uint32_t *height);
int32_t craDecodeWICFrame(CraWICInput input, uint32_t index, uint32_t maxSide, int32_t oriented,
                          CraImagePixels *output, int32_t *hasAlpha);
int32_t craEncodeImageBGRA(const uint8_t *pixels, uint32_t width, uint32_t height, int32_t jpeg,
                           float quality, uint8_t **bytes, uint32_t *size);
int32_t craEncodeImageTIFF(const uint8_t *pixels, uint32_t width, uint32_t height, uint8_t **bytes, uint32_t *size);
void craFreeImageBuffer(void *buffer);

#ifdef __cplusplus
}
#endif

#endif
