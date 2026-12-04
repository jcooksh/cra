#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <math.h>
#include <stdlib.h>
#include "WinHost.h"

struct CraDisplayLink {
    struct CraDisplayLink *next;
    HWND window;
    UINT_PTR timer;
    double lastTarget;
    double period;
    double phase;
    CraDisplayCallback callback;
    CraDisplayRelease release;
    void *context;
};

// The owning HWND dispatches messages on the UI thread.
static __declspec(thread) CraDisplayLink *links;
static __declspec(thread) UINT_PTR nextTimer;

double craDisplayMonotonicTime(void) {
    LARGE_INTEGER count, rate;
    if (QueryPerformanceFrequency(&rate) && QueryPerformanceCounter(&count))
        return (double)count.QuadPart / (double)rate.QuadPart;
    return (double)GetTickCount64() / 1000.0;
}

int craDisplayReduceMotion(void) {
    BOOL enabled = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
    return !enabled;
}

static double refreshPeriod(HWND window) {
    HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFOEXW info = {0};
    info.cbSize = sizeof(info);
    DEVMODEW mode = {0};
    mode.dmSize = sizeof(mode);
    if (monitor && GetMonitorInfoW(monitor, (MONITORINFO *)&info) &&
        EnumDisplaySettingsW(info.szDevice, ENUM_CURRENT_SETTINGS, &mode) &&
        mode.dmDisplayFrequency > 1) {
        return 1.0 / mode.dmDisplayFrequency;
    }
    return 1.0 / 60;
}

int craDisplayLinkDispatch(void *window, uintptr_t timer) {
    CraDisplayLink *link = links;
    while (link && (link->window != (HWND)window || link->timer != timer)) link = link->next;
    if (!link) return 0;
    const double now = craDisplayMonotonicTime();
    const double next = link->phase + (floor((now - link->phase) / link->period) + 1) * link->period;
    if (next <= link->lastTarget) return 1;
    link->lastTarget = next;

    // The Swift callback may invalidate and free this link before returning.
    link->callback(link->context, now, next);
    return 1;
}

CraDisplayLink *craDisplayLinkStart(void *window, CraDisplayCallback callback,
                                    CraDisplayRelease release, void *context) {
    if (!window || GetWindowThreadProcessId((HWND)window, NULL) != GetCurrentThreadId() ||
        !callback || !release || !context) return NULL;
    CraDisplayLink *link = calloc(1, sizeof(*link));
    if (!link) return NULL;
    link->period = refreshPeriod((HWND)window);
    link->phase = craDisplayMonotonicTime();
    link->callback = callback;
    link->release = release;
    link->context = context;
    link->window = (HWND)window;
    // Timer 1 belongs to PlatformWindow's general UI timer.
    if (nextTimer < 2) nextTimer = 2;
    link->timer = nextTimer++;
    const UINT interval = (UINT)floor(link->period * 1000.0);
    if (!SetTimer(link->window, link->timer, interval, NULL)) {
        free(link);
        return NULL;
    }
    link->next = links;
    links = link;
    return link;
}

void craDisplayLinkStop(CraDisplayLink *link) {
    CraDisplayLink **cursor = &links;
    while (*cursor && *cursor != link) cursor = &(*cursor)->next;
    if (!link || *cursor != link) return;
    *cursor = link->next;
    KillTimer(link->window, link->timer);
    link->release(link->context);
    free(link);
}

void craDisplayLinkStopWindow(void *window) {
    CraDisplayLink *link = links;
    while (link) {
        CraDisplayLink *next = link->next;
        if (link->window == (HWND)window) craDisplayLinkStop(link);
        link = next;
    }
}
