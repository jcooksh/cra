#include "SandboxInstallAccess.h"

#include <windows.h>
#include <wchar.h>

int wmain(int argc, wchar_t **argv) {
    wchar_t path[32768];
    wchar_t *leaf = NULL;
    if (argc != 2) return ERROR_INVALID_PARAMETER;
    DWORD length = GetFullPathNameW(argv[1], ARRAYSIZE(path), path, &leaf);
    if (!length || length >= ARRAYSIZE(path) || !leaf || wcsncmp(leaf, L".cra-app-", 9) != 0) {
        return ERROR_INVALID_PARAMETER;
    }
    return (int)CraEnsureSandboxInstallAccess((const uint16_t *)path);
}
