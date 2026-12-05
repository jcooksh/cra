#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <powrprof.h>
#include <powersetting.h>
#include <string.h>

#include "PowerSource.h"

static const GUID acdcPowerSource = {
    0x5d3e9a59, 0xe9d5, 0x4b00, { 0xa6, 0xbd, 0xff, 0x34, 0xff, 0x51, 0x65, 0x48 }
};

// Tokens distinguish callbacks that outlive an unregistration attempt. A
// separate callback lock protects the Swift context while it is in use.
typedef struct {
    SRWLOCK registrationLock;
    SRWLOCK callbackLock;
    HPOWERNOTIFY registration;
    uintptr_t nextToken;
    uintptr_t activeToken;
    CraPowerCallback handler;
    void *context;
} PowerSubscription;

static PowerSubscription powerSource;
static PowerSubscription systemPower;

typedef DWORD (*SubscribePower)(DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS *, HPOWERNOTIFY *);
typedef DWORD (WINAPI *UnsubscribePower)(HPOWERNOTIFY);

static void deliver(PowerSubscription *subscription, uintptr_t token, int32_t value) {
    AcquireSRWLockShared(&subscription->callbackLock);
    if (subscription->activeToken == token && subscription->handler)
        subscription->handler(subscription->context, value);
    ReleaseSRWLockShared(&subscription->callbackLock);
}

static uintptr_t subscribe(PowerSubscription *subscription, CraPowerCallback handler, void *context,
                           PDEVICE_NOTIFY_CALLBACK_ROUTINE notify, SubscribePower install) {
    if (!handler) return 0;
    AcquireSRWLockExclusive(&subscription->registrationLock);
    if (subscription->registration || subscription->nextToken == UINTPTR_MAX) {
        ReleaseSRWLockExclusive(&subscription->registrationLock);
        return 0;
    }
    AcquireSRWLockExclusive(&subscription->callbackLock);
    uintptr_t token = ++subscription->nextToken;
    subscription->activeToken = token;
    subscription->handler = handler;
    subscription->context = context;
    ReleaseSRWLockExclusive(&subscription->callbackLock);

    DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS recipient = { notify, (PVOID)token };
    if (install(&recipient, &subscription->registration) != ERROR_SUCCESS) {
        AcquireSRWLockExclusive(&subscription->callbackLock);
        subscription->activeToken = 0;
        subscription->handler = NULL;
        subscription->context = NULL;
        ReleaseSRWLockExclusive(&subscription->callbackLock);
        subscription->registration = NULL;
        token = 0;
    }
    ReleaseSRWLockExclusive(&subscription->registrationLock);
    return token;
}

static void unsubscribe(PowerSubscription *subscription, uintptr_t token, UnsubscribePower uninstall) {
    if (!token) return;
    AcquireSRWLockExclusive(&subscription->registrationLock);
    AcquireSRWLockExclusive(&subscription->callbackLock);
    const BOOL matches = subscription->activeToken == token;
    if (matches) {
        subscription->activeToken = 0;
        subscription->handler = NULL;
        subscription->context = NULL;
    }
    ReleaseSRWLockExclusive(&subscription->callbackLock);
    if (matches && uninstall(subscription->registration) == ERROR_SUCCESS)
        subscription->registration = NULL;
    ReleaseSRWLockExclusive(&subscription->registrationLock);
}

int32_t craPowerSourceStatus(void) {
    SYSTEM_POWER_STATUS status;
    if (!GetSystemPowerStatus(&status)) return CraPowerUnknown;
    if (status.ACLineStatus == 1) return CraPowerAC;
    if (status.ACLineStatus == 0 && status.BatteryFlag != 255 &&
        (status.BatteryFlag & 128) == 0) return CraPowerBattery;
    return CraPowerUnknown;
}

static ULONG CALLBACK notifyPowerSource(PVOID context, ULONG type, PVOID data) {
    if (type != PBT_POWERSETTINGCHANGE || !data) return ERROR_SUCCESS;
    const POWERBROADCAST_SETTING *setting = data;
    if (memcmp(&setting->PowerSetting, &acdcPowerSource, sizeof(GUID)) != 0 ||
        setting->DataLength != sizeof(DWORD)) return ERROR_SUCCESS;
    DWORD source;
    memcpy(&source, setting->Data, sizeof(source));
    if (source > CraPowerUPS) return ERROR_SUCCESS;

    deliver(&powerSource, (uintptr_t)context, (int32_t)source);
    return ERROR_SUCCESS;
}

static DWORD registerPowerSource(DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS *recipient, HPOWERNOTIFY *registration) {
    return PowerSettingRegisterNotification(&acdcPowerSource, DEVICE_NOTIFY_CALLBACK, (HANDLE)recipient, registration);
}

uintptr_t craPowerSubscribe(CraPowerCallback callback, void *context) {
    return subscribe(&powerSource, callback, context, notifyPowerSource, registerPowerSource);
}

void craPowerUnsubscribe(uintptr_t token) {
    unsubscribe(&powerSource, token, PowerSettingUnregisterNotification);
}

static ULONG CALLBACK notifySystemPower(PVOID context, ULONG type, PVOID data) {
    (void)data;
    if (type == PBT_APMSUSPEND) {
        deliver(&systemPower, (uintptr_t)context, CraSystemWillSleep);
    } else if (type == PBT_APMRESUMEAUTOMATIC) {
        deliver(&systemPower, (uintptr_t)context, CraSystemDidWake);
    }
    // A user-present resume can follow RESUMEAUTOMATIC for the same wake.
    return ERROR_SUCCESS;
}

static DWORD registerSystemPower(DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS *recipient, HPOWERNOTIFY *registration) {
    return PowerRegisterSuspendResumeNotification(DEVICE_NOTIFY_CALLBACK, (HANDLE)recipient, registration);
}

uintptr_t craSystemPowerSubscribe(CraPowerCallback callback, void *context) {
    return subscribe(&systemPower, callback, context, notifySystemPower, registerSystemPower);
}

void craSystemPowerUnsubscribe(uintptr_t token) {
    unsubscribe(&systemPower, token, PowerUnregisterSuspendResumeNotification);
}
