#ifndef CRA_WIN_WORKSPACE_H
#define CRA_WIN_WORKSPACE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void craWorkspaceReveal(const uint16_t *const *paths, size_t count);
/* Reports the new file path when the shell exposes one. Returns the operation's HRESULT. */
typedef void (*CraWorkspaceRecycled)(void *context, const uint16_t *newPath);
int32_t craWorkspaceRecycle(const uint16_t *path, size_t length,
                            void *context, CraWorkspaceRecycled report);
int craWorkspaceOpen(const uint16_t *target, size_t length, int file);
int craWorkspaceApplication(const uint16_t *target, size_t length, int file,
                            uint16_t *application, uint32_t capacity);
/* Returns an owned icon. With typeOnly set, name describes a file type and need not exist. */
void *craWorkspaceCopyIcon(const uint16_t *name, size_t length, int typeOnly, int directory);
int craWorkspaceIsCurrentApplication(const uint16_t *path, size_t length);

#ifdef __cplusplus
}
#endif

#endif
