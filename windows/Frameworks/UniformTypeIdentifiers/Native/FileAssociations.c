#include "FileAssociations.h"
#include <windows.h>

bool craReadFileAssociation(const uint16_t *key, const uint16_t *name,
                            uint16_t *value, uint32_t capacity) {
    DWORD bytes = capacity * sizeof(wchar_t);
    return RegGetValueW(HKEY_CLASSES_ROOT, key, name, RRF_RT_REG_SZ,
                        NULL, value, &bytes) == ERROR_SUCCESS;
}
