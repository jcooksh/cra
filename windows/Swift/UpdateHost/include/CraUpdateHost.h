#ifndef CRA_UPDATE_HOST_H
#define CRA_UPDATE_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraUpdateManager CraUpdateManager;
typedef char *(*CraUpdateDecodeFeed)(
    void *context, const uint8_t *envelope, size_t envelopeLength);

void CraUpdateInitialize(void);
CraUpdateManager *CraUpdateCreate(const char *baseURL, const char *packageID,
                                  const char *channel, CraUpdateDecodeFeed decode, void *context);
void CraUpdateDestroy(CraUpdateManager *manager);

// -1 error, 0 up to date, 1 verified update is ready to apply.
int CraUpdateCheck(CraUpdateManager *manager);
const char *CraUpdatePendingVersion(const CraUpdateManager *manager);
const char *CraUpdateLastError(const CraUpdateManager *manager);
bool CraUpdateApplyOnExit(CraUpdateManager *manager);

bool CraUpdateVerifySignature(const uint8_t *publicKey, size_t publicKeyLength,
                              const uint8_t *payload, size_t payloadLength,
                              const uint8_t *signature, size_t signatureLength);

// Downloads and validates the pinned Microsoft installer before launching it.
bool CraInstallWindowsAppRuntime(const char *url, const uint16_t *path, uint64_t size,
                                const char *sha256, char *error, size_t errorCapacity);

// The decode callback copies its verified JSON using this allocator.
char *CraUpdateCopyFeed(const uint8_t *bytes, size_t length);

#ifdef __cplusplus
}
#endif

#endif
