#ifndef CRA_POWER_SOURCE_H
#define CRA_POWER_SOURCE_H

#include <stdint.h>

enum {
    CraPowerUnknown = -1,
    CraPowerAC = 0,
    CraPowerBattery = 1,
    CraPowerUPS = 2
};

typedef void (*CraPowerCallback)(void *context, int32_t source);

int32_t craPowerSourceStatus(void);
uintptr_t craPowerSubscribe(CraPowerCallback callback, void *context);
void craPowerUnsubscribe(uintptr_t token);

#endif
