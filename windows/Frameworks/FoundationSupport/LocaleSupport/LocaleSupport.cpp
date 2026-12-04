#include <icu.h>
#include "LocaleSupport.h"

int32_t craPreferredLocale(const char *const *available, int32_t availableCount,
                           const char **preferred, int32_t preferredCount,
                           char *output, int32_t capacity) {
    if (availableCount <= 0 || preferredCount <= 0 || capacity <= 0) return 0;
    UErrorCode error = U_ZERO_ERROR;
    UEnumeration *locales = uenum_openCharStringsEnumeration(available, availableCount, &error);
    if (U_FAILURE(error) || !locales) return 0;

    UAcceptResult accepted = ULOC_ACCEPT_FAILED;
    const int32_t length = uloc_acceptLanguage(output, capacity, &accepted,
                                              preferred, preferredCount, locales, &error);
    uenum_close(locales);
    return U_SUCCESS(error) && accepted != ULOC_ACCEPT_FAILED && length < capacity ? length : 0;
}
