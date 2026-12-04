#ifndef CRA_DRAWING_H
#define CRA_DRAWING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* dc is a Win32 HDC; path is UTF-16. A frame dimension of -1 uses the image size. */
int32_t craDrawImage(void *dc, const uint16_t *path, int32_t x, int32_t y, int32_t width, int32_t height,
                     int32_t resizable, int32_t interpolation);

#ifdef __cplusplus
}
#endif

#endif
