#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern int32_t craSettingsFoundationEqual(const void *, const void *);
__declspec(dllimport) void swift_release(void *);

// Only the verified SettingsMerge object binds these two imports. Both operands
// come from the Windows Swift bridge and remain Swift-owned.
static uint8_t settings_equal(void *lhs, const char *selector, void *rhs) {
    if (!lhs || !rhs || !selector || strcmp(selector, "isEqual:") != 0) abort();
    const int32_t result = craSettingsFoundationEqual(lhs, rhs);
    if (result < 0) abort();
    return (uint8_t)result;
}

static void settings_release(void *object) {
    swift_release(object);
}

uint8_t (*const __imp_craSettingsIsEqual)(void *, const char *, void *) = settings_equal;
void (*const __imp_craSettingsRelease)(void *) = settings_release;
