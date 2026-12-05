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

int32_t craDecodeImageFile(const uint16_t *path, CraImagePixels *output);
int32_t craDecodeImageData(const uint8_t *bytes, uint32_t size, CraImagePixels *output);
int32_t craEncodeImagePNG(const uint8_t *rgba, uint32_t width, uint32_t height, uint32_t stride,
                          uint8_t **bytes, uint32_t *size);
void craFreeImageBuffer(void *buffer);

#ifdef __cplusplus
}
#endif

#endif
