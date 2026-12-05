#ifndef CRA_SYNC_IDENTITY_H
#define CRA_SYNC_IDENTITY_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

size_t craReadSyncSystemID(uint8_t *output, size_t capacity);
size_t craReadSyncUserSID(uint8_t *output, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif
