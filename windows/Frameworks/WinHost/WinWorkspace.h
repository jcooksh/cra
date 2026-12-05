#ifndef CRA_WIN_WORKSPACE_H
#define CRA_WIN_WORKSPACE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void craWorkspaceReveal(const uint16_t *const *paths, size_t count);
int craWorkspaceOpen(const uint16_t *target, size_t length, int file);
int craWorkspaceApplication(const uint16_t *target, size_t length, int file,
                            uint16_t *application, uint32_t capacity);
int craWorkspaceIsCurrentApplication(const uint16_t *path, size_t length);

#ifdef __cplusplus
}
#endif

#endif
