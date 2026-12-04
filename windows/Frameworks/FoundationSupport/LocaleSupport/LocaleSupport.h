#ifndef CRA_LOCALE_SUPPORT_H
#define CRA_LOCALE_SUPPORT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t craPreferredLocale(const char *const *available, int32_t availableCount,
                           const char **preferred, int32_t preferredCount,
                           char *output, int32_t capacity);

#ifdef __cplusplus
}
#endif

#endif
