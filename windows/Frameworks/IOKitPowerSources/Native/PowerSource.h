#ifndef CRA_POWER_SOURCE_H
#define CRA_POWER_SOURCE_H

#include <stdint.h>

enum {
    CraPowerUnknown = -1,
    CraPowerAC = 0,
    CraPowerBattery = 1,
    CraPowerUPS = 2
};

enum {
    CraSystemWillSleep = 0,
    CraSystemDidWake = 1
};

typedef void (*CraPowerCallback)(void *context, int32_t event);

int32_t craPowerSourceStatus(void);
uintptr_t craPowerSubscribe(CraPowerCallback callback, void *context);
void craPowerUnsubscribe(uintptr_t token);
uintptr_t craSystemPowerSubscribe(CraPowerCallback callback, void *context);
void craSystemPowerUnsubscribe(uintptr_t token);

#endif
