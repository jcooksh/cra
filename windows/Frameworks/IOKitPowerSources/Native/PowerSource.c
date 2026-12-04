#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <powrprof.h>
#include <powersetting.h>
#include <string.h>

#include "PowerSource.h"

static const GUID acdcPowerSource = {
    0x5d3e9a59, 0xe9d5, 0x4b00, { 0xa6, 0xbd, 0xff, 0x34, 0xff, 0x51, 0x65, 0x48 }
};

// Cra owns one process-wide power source. The monotonically increasing token
// makes callbacks from an old registration inert without keeping Swift alive.
static SRWLOCK registrationLock = SRWLOCK_INIT;
static SRWLOCK callbackLock = SRWLOCK_INIT;
static HPOWERNOTIFY registration;
static uintptr_t nextToken;
static uintptr_t activeToken;
static CraPowerCallback handler;
static void *handlerContext;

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

    AcquireSRWLockShared(&callbackLock);
    if (activeToken == (uintptr_t)context && handler) {
        handler(handlerContext, (int32_t)source);
    }
    ReleaseSRWLockShared(&callbackLock);
    return ERROR_SUCCESS;
}

uintptr_t craPowerSubscribe(CraPowerCallback callback, void *context) {
    if (!callback) return 0;
    AcquireSRWLockExclusive(&registrationLock);
    if (registration || nextToken == UINTPTR_MAX) {
        ReleaseSRWLockExclusive(&registrationLock);
        return 0;
    }

    AcquireSRWLockExclusive(&callbackLock);
    uintptr_t token = ++nextToken;
    activeToken = token;
    handler = callback;
    handlerContext = context;
    ReleaseSRWLockExclusive(&callbackLock);

    DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS recipient = { notifyPowerSource, (PVOID)token };
    if (PowerSettingRegisterNotification(&acdcPowerSource, DEVICE_NOTIFY_CALLBACK,
                                         (HANDLE)&recipient, &registration) != ERROR_SUCCESS) {
        AcquireSRWLockExclusive(&callbackLock);
        activeToken = 0;
        handler = NULL;
        handlerContext = NULL;
        ReleaseSRWLockExclusive(&callbackLock);
        registration = NULL;
        token = 0;
    }
    ReleaseSRWLockExclusive(&registrationLock);
    return token;
}

void craPowerUnsubscribe(uintptr_t token) {
    if (!token) return;
    AcquireSRWLockExclusive(&registrationLock);
    AcquireSRWLockExclusive(&callbackLock);
    const BOOL matches = activeToken == token;
    if (matches) {
        activeToken = 0;
        handler = NULL;
        handlerContext = NULL;
    }
    ReleaseSRWLockExclusive(&callbackLock);
    if (matches && PowerSettingUnregisterNotification(registration) == ERROR_SUCCESS) {
        registration = NULL;
    }
    ReleaseSRWLockExclusive(&registrationLock);
}
