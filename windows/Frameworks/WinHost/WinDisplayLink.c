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

static unsigned displayFrequency(const WCHAR *device) {
    DEVMODEW mode = {0};
    mode.dmSize = sizeof(mode);
    if (EnumDisplaySettingsW(device, ENUM_CURRENT_SETTINGS, &mode) &&
        mode.dmDisplayFrequency > 1) {
        return mode.dmDisplayFrequency;
    }
    return 0;
}

static double refreshPeriod(HWND window) {
    HMONITOR monitor = MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFOEXW info = {0};
    info.cbSize = sizeof(info);
    const unsigned hz = monitor && GetMonitorInfoW(monitor, (MONITORINFO *)&info)
        ? displayFrequency(info.szDevice) : 0;
    return 1.0 / (hz ? hz : 60);
}

typedef HRESULT (WINAPI *CraGetMonitorDpi)(HMONITOR, int, UINT *, UINT *);

struct CraScreenEnumeration {
    CraScreenVisitor visit;
    void *context;
    CraGetMonitorDpi dpi;
    UINT32 pathCount;
    DISPLAYCONFIG_PATH_INFO *paths;
};

static DISPLAYCONFIG_PATH_INFO *activePaths(UINT32 *count) {
    for (int attempt = 0; attempt < 2; ++attempt) {
        UINT32 paths = 0, modes = 0;
        if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &paths, &modes)) return NULL;
        if (!paths || !modes) return NULL;
        DISPLAYCONFIG_PATH_INFO *pathList = calloc(paths, sizeof(*pathList));
        DISPLAYCONFIG_MODE_INFO *modeList = calloc(modes, sizeof(*modeList));
        LONG result = pathList && modeList
            ? QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &paths, pathList, &modes, modeList, NULL)
            : ERROR_OUTOFMEMORY;
        free(modeList);
        if (result == ERROR_SUCCESS) {
            *count = paths;
            return pathList;
        }
        free(pathList);
        if (result != ERROR_INSUFFICIENT_BUFFER) break;
    }
    return NULL;
}

static DISPLAYCONFIG_TARGET_DEVICE_NAME targetFor(
    const struct CraScreenEnumeration *enumeration, const WCHAR *device) {
    for (UINT32 i = 0; i < enumeration->pathCount; ++i) {
        const DISPLAYCONFIG_PATH_INFO *path = &enumeration->paths[i];
        DISPLAYCONFIG_SOURCE_DEVICE_NAME source = {0};
        source.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
        source.header.size = sizeof(source);
        source.header.adapterId = path->sourceInfo.adapterId;
        source.header.id = path->sourceInfo.id;
        if (DisplayConfigGetDeviceInfo(&source.header) || lstrcmpiW(device, source.viewGdiDeviceName)) continue;
        DISPLAYCONFIG_TARGET_DEVICE_NAME target = {0};
        target.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
        target.header.size = sizeof(target);
        target.header.adapterId = path->targetInfo.adapterId;
        target.header.id = path->targetInfo.id;
        if (!DisplayConfigGetDeviceInfo(&target.header)) return target;
    }
    DISPLAYCONFIG_TARGET_DEVICE_NAME missing = {0};
    return missing;
}

static CraRect fromDesktopRect(RECT rect) {
    return (CraRect){ rect.left, rect.top, (double)rect.right - rect.left, (double)rect.bottom - rect.top };
}

static BOOL CALLBACK visitMonitor(HMONITOR monitor, HDC dc, LPRECT rect, LPARAM data) {
    (void)dc;
    (void)rect;
    const struct CraScreenEnumeration *enumeration = (const struct CraScreenEnumeration *)data;
    MONITORINFOEXW info = {0};
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(monitor, (MONITORINFO *)&info) || IsRectEmpty(&info.rcMonitor)) return TRUE;
    const DISPLAYCONFIG_TARGET_DEVICE_NAME target = targetFor(enumeration, info.szDevice);
    DISPLAY_DEVICEW fallback = {0};
    fallback.cb = sizeof(fallback);
    if (!target.monitorFriendlyDeviceName[0] || !target.monitorDevicePath[0]) {
        EnumDisplayDevicesW(info.szDevice, 0, &fallback, EDD_GET_DEVICE_INTERFACE_NAME);
    }
    const WCHAR *name = target.monitorFriendlyDeviceName[0] ? target.monitorFriendlyDeviceName
        : fallback.DeviceString[0] ? fallback.DeviceString : info.szDevice;
    const WCHAR *identity = target.monitorDevicePath[0] ? target.monitorDevicePath
        : fallback.DeviceID[0] ? fallback.DeviceID : info.szDevice;
    UINT dpi = 0, dpiY = 0;
    if (enumeration->dpi) enumeration->dpi(monitor, 0 /* MDT_EFFECTIVE_DPI */, &dpi, &dpiY);
    if (!dpi) dpi = GetDpiForSystem();
    CraScreenInfo screen = {
        .monitor = monitor,
        .frame = fromDesktopRect(info.rcMonitor),
        .workArea = fromDesktopRect(info.rcWork),
        .dpi = dpi ? dpi : 96,
        .refreshHz = displayFrequency(info.szDevice),
        .primary = (info.dwFlags & MONITORINFOF_PRIMARY) != 0,
        .builtIn = target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_INTERNAL ||
                   target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_DISPLAYPORT_EMBEDDED ||
                   target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_UDI_EMBEDDED ||
                   target.outputTechnology == DISPLAYCONFIG_OUTPUT_TECHNOLOGY_LVDS,
        .name = (const uint16_t *)name,
        .identity = (const uint16_t *)identity,
        .device = (const uint16_t *)info.szDevice
    };
    enumeration->visit(enumeration->context, &screen);
    return TRUE;
}

void craVisitScreens(CraScreenVisitor visit, void *context) {
    if (!visit) return;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    DPI_AWARENESS_CONTEXT previous = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HMODULE shcore = LoadLibraryExW(L"shcore.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    struct CraScreenEnumeration enumeration = {
        .visit = visit,
        .context = context,
        .dpi = shcore ? (CraGetMonitorDpi)GetProcAddress(shcore, "GetDpiForMonitor") : NULL
    };
    enumeration.paths = activePaths(&enumeration.pathCount);
    EnumDisplayMonitors(NULL, NULL, visitMonitor, (LPARAM)&enumeration);
    free(enumeration.paths);
    if (shcore) FreeLibrary(shcore);
    if (previous) SetThreadDpiAwarenessContext(previous);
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
