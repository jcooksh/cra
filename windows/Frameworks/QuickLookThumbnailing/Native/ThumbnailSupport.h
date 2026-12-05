#ifndef CRA_THUMBNAIL_SUPPORT_H
#define CRA_THUMBNAIL_SUPPORT_H

#include "CraDrawing.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Returns an HRESULT. On success, output owns a top-down premultiplied BGRA buffer. */
int32_t craReadShellThumbnail(const uint16_t *path, uint32_t width, uint32_t height, CraImagePixels *output);

#ifdef __cplusplus
}
#endif

#endif
