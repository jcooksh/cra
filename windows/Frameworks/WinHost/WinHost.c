#define WIN32_LEAN_AND_MEAN
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <windowsx.h>
#include <commctrl.h>
#include <imm.h>
#pragma comment(lib, "imm32.lib")
#include <wtsapi32.h>
#pragma comment(lib, "wtsapi32.lib")
#pragma comment(lib, "dwmapi.lib")
#include <oleacc.h>
#include <dwmapi.h>
#include <shobjidl.h>
#include <stdlib.h>
#include <wchar.h>
#include <math.h>
#include <limits.h>
#include "WinHost.h"
#include "WindowsKeyCodes.h"

static void captureTextEditBackgrounds(HWND parent, HDC canvas, const RECT *painted);

typedef struct {
    HDC dc;
    HBITMAP bitmap;
    HGDIOBJ previous;
    LONG width, height;
} CraPaintBuffer;

static void releasePaintBuffer(CraPaintBuffer *buffer) {
    if (buffer->previous) SelectObject(buffer->dc, buffer->previous);
    if (buffer->bitmap) DeleteObject(buffer->bitmap);
    if (buffer->dc) DeleteDC(buffer->dc);
    *buffer = (CraPaintBuffer){0};
}

static BOOL preparePaintBuffer(CraPaintBuffer *buffer, HDC screen, LONG width, LONG height) {
    releasePaintBuffer(buffer);
    if (width <= 0 || height <= 0) return FALSE;
    buffer->dc = CreateCompatibleDC(screen);
    if (buffer->dc) buffer->bitmap = CreateCompatibleBitmap(screen, width, height);
    if (buffer->bitmap) {
        HGDIOBJ previous = SelectObject(buffer->dc, buffer->bitmap);
        if (previous && previous != HGDI_ERROR) {
            buffer->previous = previous;
            buffer->width = width;
            buffer->height = height;
            return TRUE;
        }
    }
    releasePaintBuffer(buffer);
    return FALSE;
}

struct CraWindow {
    HWND hwnd;
    CraWindowCallback callback;
    void *context;
    CraPaintBuffer paintBuffer;
    uint64_t paintGeneration;
    BOOL paintClean;
    BOOL inLiveMove;
    BOOL dragQueued;
    BOOL resizePreview;
    BOOL resizeNeedsPaint;
    BOOL tracking;
    BOOL creating;
    BOOL closing;
    BOOL orderingAttached;
    BOOL hasScreenOrigin;
    POINT screenOrigin;
    HWND attachedParent;
    int attachedOrder;
    HWND fullscreenOwner;
    unsigned collectionBehavior;
    BOOL panel;
    BOOL captionConfigured;
    unsigned captionStyle, captionHidden, captionDisabled, captionAppearance;
    BOOL clientCaption;
    BOOL backgroundDraggable;
    unsigned panelOptions;
    BOOL floatingLevel;
    BOOL activationSuppressed;
    BOOL applicationHidden;
    BOOL accessory;
    BOOL requestedVisible;
    unsigned modalInputBlocks;
    BOOL wasEnabledBeforeModal;
    BOOL desktopBackdrop;
    BOOL transparentClient;
    BOOL compositionNeedsRefresh;
    BOOL suppressNativeShadow;
    BOOL nativeShadowSuppressed;
    LONG_PTR managedLayerStyles;
    int minimumWidth, minimumHeight;
    BOOL fullscreen;
    WINDOWPLACEMENT windowedPlacement;
    LONG_PTR windowedStyle, windowedExtendedStyle;
    CraWindow *next;
};

// Window lifetime and WM_QUIT belong to the thread that owns the HWNDs.
static __declspec(thread) unsigned windowCount;
static __declspec(thread) CraWindow *windows;
static __declspec(thread) HICON applicationLargeIcon, applicationSmallIcon;
static __declspec(thread) CraLastWindowClosedCallback lastWindowClosed;
static __declspec(thread) HHOOK fullscreenKeyboardHook;
static __declspec(thread) BOOL forwardingFullscreenKey;
static __declspec(thread) CraWindowOcclusionInvalidation occlusionInvalidation;
static const wchar_t className[] = L"CraFrameworkWindow";
// The existing Chromium viewport owns the frame while this property is set.
static const wchar_t hostedFullscreenProperty[] = L"CraHostedContentFullscreen";
static const UINT_PTR timerID = 1;
static const UINT_PTR resizePreviewTimerID = 0x43524152;
enum { closeFromApp = WM_APP + 1, dragFromApp = WM_APP + 2 };

// A hidden window observes only the process's own Windows session.
static __declspec(thread) HWND sessionObserver;
static __declspec(thread) DWORD observedSession;
static __declspec(thread) int sessionLockState = -1;

static int querySessionLock(DWORD session) {
    LPWSTR buffer = NULL;
    DWORD size = 0;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, session, WTSSessionInfoEx, &buffer, &size))
        return -1;
    const WTSINFOEXW *info = (const WTSINFOEXW *)buffer;
    int state = -1;
    if (size >= sizeof(*info) && info->Level == 1 && info->Data.WTSInfoExLevel1.SessionId == session) {
        const LONG flags = info->Data.WTSInfoExLevel1.SessionFlags;
        if (flags == WTS_SESSIONSTATE_LOCK) state = 1;
        else if (flags == WTS_SESSIONSTATE_UNLOCK) state = 0;
    }
    WTSFreeMemory(buffer);
    return state;
}

static LRESULT CALLBACK sessionObserverProc(HWND hwnd, UINT message, WPARAM reason, LPARAM session) {
    if (message == WM_WTSSESSION_CHANGE && (DWORD)session == observedSession) {
        switch (reason) {
        case WTS_SESSION_LOCK:
        case WTS_SESSION_UNLOCK:
        case WTS_CONSOLE_CONNECT:
        case WTS_CONSOLE_DISCONNECT:
        case WTS_REMOTE_CONNECT:
        case WTS_REMOTE_DISCONNECT:
        case WTS_SESSION_DESKTOP_READY:
            sessionLockState = querySessionLock(observedSession);
            if (occlusionInvalidation) occlusionInvalidation();
            break;
        }
        return 0;
    }
    return DefWindowProcW(hwnd, message, reason, session);
}

void craEnsurePerMonitorDpiAwareness(void) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

int craSessionLockState(void) {
    if (sessionObserver) {
        if (sessionLockState < 0) sessionLockState = querySessionLock(observedSession);
        return sessionLockState;
    }
    craEnsurePerMonitorDpiAwareness();
    if (!ProcessIdToSessionId(GetCurrentProcessId(), &observedSession)) return -1;
    const WNDCLASSW observerClass = {
        .lpfnWndProc = sessionObserverProc,
        .hInstance = GetModuleHandleW(NULL),
        .lpszClassName = L"CraSessionLockObserver"
    };
    if (RegisterClassW(&observerClass) || GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
        HWND hwnd = CreateWindowExW(0, observerClass.lpszClassName, L"", WS_POPUP,
                                    0, 0, 0, 0, NULL, NULL, observerClass.hInstance, NULL);
        if (hwnd) {
            if (WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION)) sessionObserver = hwnd;
            else DestroyWindow(hwnd);
        }
    }
    sessionLockState = querySessionLock(observedSession);
    return sessionLockState;
}

void craStopObservingSessionLock(void) {
    if (!sessionObserver) return;
    WTSUnRegisterSessionNotification(sessionObserver);
    DestroyWindow(sessionObserver);
    sessionObserver = NULL;
    sessionLockState = -1;
}

void craWindowSetMinimumContentSize(CraWindow *window, int width, int height) {
    if (!window) return;
    window->minimumWidth = width;
    window->minimumHeight = height;
}

int craSystemHighContrast(void) {
    HIGHCONTRASTW settings = {.cbSize = sizeof(HIGHCONTRASTW)};
    // Fall back to solid material if the setting cannot be read.
    return !SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(settings), &settings, 0) ||
           (settings.dwFlags & HCF_HIGHCONTRASTON) != 0;
}

static int captionHeight(HWND hwnd, unsigned dpi) {
    const LONG_PTR extended = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    return GetSystemMetricsForDpi((extended & WS_EX_TOOLWINDOW) ? SM_CYSMCAPTION : SM_CYCAPTION, dpi);
}

static BOOL hasClientCaption(CraWindow *window) {
    return window->clientCaption && !window->fullscreen &&
           !GetPropW(window->hwnd, hostedFullscreenProperty);
}

static BOOL adjustContentInsets(CraWindow *window, RECT *rect, DWORD style, DWORD extended, UINT dpi) {
    if (!AdjustWindowRectExForDpi(rect, style, GetMenu(window->hwnd) != NULL, extended, dpi)) return FALSE;
    if (hasClientCaption(window)) rect->top += captionHeight(window->hwnd, dpi);
    return TRUE;
}

typedef HRESULT (WINAPI *SetDwmAttribute)(HWND, DWORD, LPCVOID, DWORD);

static BOOL applyShadowPolicy(CraWindow *window, SetDwmAttribute setAttribute, BOOL composingClient) {
    // DWM's shadow policy also controls its frame extension. Preserve the
    // acrylic or transparent client when Windows couples these two effects.
    const BOOL suppress = window->suppressNativeShadow && !composingClient;
    if (window->nativeShadowSuppressed == suppress && !window->compositionNeedsRefresh) return TRUE;
    const enum DWMNCRENDERINGPOLICY policy = suppress ? DWMNCRP_DISABLED : DWMNCRP_USEWINDOWSTYLE;
    if (FAILED(setAttribute(window->hwnd, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy)))) return FALSE;
    window->nativeShadowSuppressed = suppress;
    return TRUE;
}

void craWindowSetShadow(CraWindow *window, int enabled) {
    if (!window || !window->hwnd) return;
    window->suppressNativeShadow = !enabled;
    if (window->nativeShadowSuppressed == (window->suppressNativeShadow &&
        !window->desktopBackdrop && !window->transparentClient && !hasClientCaption(window)) && !window->compositionNeedsRefresh) return;
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dwm) return;
    SetDwmAttribute setAttribute = (SetDwmAttribute)GetProcAddress(dwm, "DwmSetWindowAttribute");
    if (setAttribute) applyShadowPolicy(window, setAttribute, window->desktopBackdrop || window->transparentClient || hasClientCaption(window));
    FreeLibrary(dwm);
}

void craWindowSetDarkMode(CraWindow *window, int dark) {
    if (!window || !window->hwnd) return;
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dwm) return;
    SetDwmAttribute setAttribute = (SetDwmAttribute)GetProcAddress(dwm, "DwmSetWindowAttribute");
    if (setAttribute) {
        const BOOL enabled = dark != 0;
        const DWORD modernAttribute = 20; /* DWMWA_USE_IMMERSIVE_DARK_MODE (Windows 10 20H1+ / 11) */
        const DWORD legacyAttribute = 19; /* Pre-20H1 Windows 10 dark mode attribute */
        if (FAILED(setAttribute(window->hwnd, modernAttribute, &enabled, sizeof(enabled)))) {
            setAttribute(window->hwnd, legacyAttribute, &enabled, sizeof(enabled));
        }
    }
    FreeLibrary(dwm);
}

void craWindowSetTransitionsDisabled(CraWindow *window, int disabled) {
    if (!window || !window->hwnd) return;
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dwm) return;
    SetDwmAttribute setAttribute = (SetDwmAttribute)GetProcAddress(dwm, "DwmSetWindowAttribute");
    const BOOL suppress = disabled != 0;
    if (setAttribute) setAttribute(window->hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, &suppress, sizeof(suppress));
    FreeLibrary(dwm);
}

static BOOL setClientComposition(CraWindow *window, BOOL acrylic, BOOL transparent) {
    if (!window || !window->hwnd) return FALSE;
    if (!window->compositionNeedsRefresh && window->desktopBackdrop == acrylic &&
        window->transparentClient == transparent) return TRUE;

    typedef HRESULT (WINAPI *ExtendFrameFn)(HWND, const MARGINS *);
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!dwm) return FALSE;
    SetDwmAttribute setAttribute = (SetDwmAttribute)GetProcAddress(dwm, "DwmSetWindowAttribute");
    ExtendFrameFn extendFrame = (ExtendFrameFn)GetProcAddress(dwm, "DwmExtendFrameIntoClientArea");
    BOOL applied = FALSE;
    const BOOL caption = hasClientCaption(window);
    if (setAttribute && extendFrame && applyShadowPolicy(window, setAttribute, acrylic || transparent || caption)) {
        enum DWM_SYSTEMBACKDROP_TYPE backdrop = acrylic ? DWMSBT_TRANSIENTWINDOW : (transparent ? DWMSBT_NONE : DWMSBT_AUTO);
        MARGINS margins = {(acrylic || transparent) ? -1 : 0, 0,
                           caption ? captionHeight(window->hwnd, GetDpiForWindow(window->hwnd)) : 0, 0};
        const HRESULT backdropResult = setAttribute(window->hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));
        if (SUCCEEDED(backdropResult) || (!acrylic && !transparent && !window->desktopBackdrop && !window->transparentClient)) {
            applied = SUCCEEDED(extendFrame(window->hwnd, &margins));
            if (!applied) {
                backdrop = window->desktopBackdrop ? DWMSBT_TRANSIENTWINDOW :
                    (window->transparentClient ? DWMSBT_NONE : DWMSBT_AUTO);
                setAttribute(window->hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));
            }
        }
        if (!applied) applyShadowPolicy(window, setAttribute, window->desktopBackdrop || window->transparentClient || hasClientCaption(window));
    }
    if (applied) {
        const BOOL changed = window->desktopBackdrop != acrylic || window->transparentClient != transparent;
        if (changed) { ++window->paintGeneration; window->paintClean = FALSE; }
        window->desktopBackdrop = acrylic;
        window->transparentClient = transparent;
        window->compositionNeedsRefresh = FALSE;
        if (changed && occlusionInvalidation) occlusionInvalidation();
    }
    FreeLibrary(dwm);
    return applied;
}

int craSetDesktopBackdrop(CraWindow *window, int enabled) {
    return window && setClientComposition(window, enabled != 0, window->transparentClient) && enabled;
}

int craSetTransparentWindowBackground(CraWindow *window, int enabled) {
    return window && setClientComposition(window, window->desktopBackdrop, enabled != 0) && enabled;
}

void craClearDesktopBackdrop(void *dc, CraRect rect) {
    int left = (int)floor(rect.x);
    int top = (int)floor(rect.y);
    int right = (int)ceil(rect.x + rect.width);
    int bottom = (int)ceil(rect.y + rect.height);
    // DWM exposes the extended frame at zero-valued client pixels.
    PatBlt(dc, left, top, right - left, bottom - top, BLACKNESS);
}

static void setWindowIcons(HWND hwnd, HICON largeIcon, HICON smallIcon) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG, (LPARAM)largeIcon);
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL, (LPARAM)smallIcon);
}

CraIconSize craApplicationIconSize(int smallIcon) {
    craEnsurePerMonitorDpiAwareness();
    UINT dpi = GetDpiForSystem();
    return (CraIconSize){
        (uint32_t)GetSystemMetricsForDpi(smallIcon ? SM_CXSMICON : SM_CXICON, dpi),
        (uint32_t)GetSystemMetricsForDpi(smallIcon ? SM_CYSMICON : SM_CYICON, dpi)
    };
}

static HICON createIconOrCursor(const uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride,
                               BOOL icon, uint32_t hotX, uint32_t hotY) {
    if (!pixels || !width || !height || width > 256 || height > 256 || stride < width * 4) return NULL;

    BITMAPINFO bgra = {0};
    bgra.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bgra.bmiHeader.biWidth = (LONG)width;
    bgra.bmiHeader.biHeight = -(LONG)height;
    bgra.bmiHeader.biPlanes = 1;
    bgra.bmiHeader.biBitCount = 32;
    struct { BITMAPINFOHEADER header; RGBQUAD palette[2]; } monochrome = {0};
    monochrome.header = bgra.bmiHeader;
    monochrome.header.biBitCount = 1;
    monochrome.palette[1] = (RGBQUAD){255, 255, 255, 0};

    void *colorBits = NULL, *maskBits = NULL;
    HBITMAP color = CreateDIBSection(NULL, &bgra, DIB_RGB_COLORS, &colorBits, NULL, 0);
    HBITMAP mask = CreateDIBSection(NULL, (const BITMAPINFO *)&monochrome, DIB_RGB_COLORS, &maskBits, NULL, 0);
    HICON result = NULL;
    if (color && mask && colorBits && maskBits) {
        const uint32_t maskStride = ((width + 31) / 32) * 4;
        ZeroMemory(maskBits, maskStride * height);
        for (uint32_t y = 0; y < height; ++y) {
            const uint8_t *source = pixels + (size_t)y * stride;
            uint8_t *dst = (uint8_t *)colorBits + y * width * 4;
            uint8_t *maskRow = (uint8_t *)maskBits + y * maskStride;
            for (uint32_t x = 0; x < width; ++x, source += 4, dst += 4) {
                dst[0] = source[icon ? 2 : 0];
                dst[1] = source[1];
                dst[2] = source[icon ? 0 : 2];
                dst[3] = source[3];
                if (!source[3]) maskRow[x / 8] |= (uint8_t)(0x80 >> (x % 8));
            }
        }
        ICONINFO info = {0};
        info.fIcon = icon;
        info.xHotspot = hotX;
        info.yHotspot = hotY;
        info.hbmMask = mask;
        info.hbmColor = color;
        result = CreateIconIndirect(&info);
    }
    if (mask) DeleteObject(mask);
    if (color) DeleteObject(color);
    return result;
}

void *craCreateWindowIcon(const uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride) {
    return createIconOrCursor(pixels, width, height, stride, TRUE, 0, 0);
}

void *craCreateImageCursor(const uint8_t *bgra, uint32_t width, uint32_t height, uint32_t hotX, uint32_t hotY) {
    if (hotX >= width || hotY >= height || width > 256 || height > 256) return NULL;
    return createIconOrCursor(bgra, width, height, width * 4, FALSE, hotX, hotY);
}

void craDestroyWindowIcon(void *icon) { if (icon) DestroyIcon((HICON)icon); }

void craSetApplicationIcons(void *largeIcon, void *smallIcon) {
    HICON previousLarge = applicationLargeIcon, previousSmall = applicationSmallIcon;
    applicationLargeIcon = (HICON)largeIcon;
    applicationSmallIcon = (HICON)smallIcon;
    for (CraWindow *window = windows; window; window = window->next) {
        setWindowIcons(window->hwnd, applicationLargeIcon, applicationSmallIcon);
    }
    if (previousLarge != applicationLargeIcon) craDestroyWindowIcon(previousLarge);
    if (previousSmall != applicationSmallIcon) craDestroyWindowIcon(previousSmall);
}

// TPM_RETURNCMD returns an item ID in BOOL, which Swift otherwise imports as Bool.
int32_t craTrackPopupMenu(void *menu, void *owner, int32_t x, int32_t y) {
    return TrackPopupMenuEx((HMENU)menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, x, y, (HWND)owner, NULL);
}

void *craSaveDialogOwner(void *requested) {
    HWND active = GetActiveWindow();
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == requested && IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    if (requested) return NULL;
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == active && IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    for (CraWindow *window = windows; window; window = window->next) {
        if (IsWindowVisible(window->hwnd)) return window->hwnd;
    }
    return NULL;
}

static CraWindow *findApplicationWindow(HWND hwnd) {
    if (!hwnd) return NULL;
    for (CraWindow *window = windows; window; window = window->next) {
        if (window->hwnd == hwnd) return window;
    }
    return NULL;
}

static void markPaintDirty(HWND hwnd) {
    CraWindow *window = findApplicationWindow(hwnd);
    if (window) { ++window->paintGeneration; window->paintClean = FALSE; }
}

static BOOL invalidateHostRect(HWND hwnd, const RECT *rect, BOOL erase) {
    markPaintDirty(hwnd);
    return InvalidateRect(hwnd, rect, erase);
}

static void finishResizePreview(CraWindow *window) {
    if (!window->resizePreview && !window->resizeNeedsPaint) return;
    KillTimer(window->hwnd, resizePreviewTimerID);
    window->resizePreview = FALSE;
    if (window->resizeNeedsPaint) {
        window->resizeNeedsPaint = FALSE;
        invalidateHostRect(window->hwnd, NULL, FALSE);
    }
}

static BOOL isFullscreenAuxiliary(const CraWindow *window) {
    return (window->collectionBehavior & (CraCollectionFullscreenPrimary | CraCollectionFullscreenAuxiliary)) ==
        CraCollectionFullscreenAuxiliary;
}

static BOOL setNativeWindowOwner(HWND hwnd, HWND owner) {
    if (GetWindow(hwnd, GW_OWNER) == owner) return TRUE;
    SetLastError(ERROR_SUCCESS);
    return SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, (LONG_PTR)owner) != 0 || GetLastError() == ERROR_SUCCESS;
}

static void setFullscreenOwner(CraWindow *window, HWND owner) {
    if (window->attachedParent || window->fullscreenOwner == owner) return;
    const HWND hwnd = window->hwnd;
    if (setNativeWindowOwner(hwnd, owner) && findApplicationWindow(hwnd) == window) {
        window->fullscreenOwner = owner;
    }
}

static void releaseFullscreenFollowers(HWND owner) {
    for (CraWindow *window = windows; window; window = window->next)
        if (window->fullscreenOwner == owner) setFullscreenOwner(window, NULL);
}

static void attachToForegroundFullscreenWindow(CraWindow *window) {
    if (!isFullscreenAuxiliary(window) || window->attachedParent) return;
    CraWindow *anchor = findApplicationWindow(craForegroundApplicationWindow());
    if (anchor == window) return; // Keep our owner when the auxiliary window itself is key.
    for (; anchor && !anchor->closing; anchor = findApplicationWindow(GetWindow(anchor->hwnd, GW_OWNER))) {
        if (anchor == window) return;
        if (anchor->fullscreen || GetPropW(anchor->hwnd, hostedFullscreenProperty)) {
            setFullscreenOwner(window, anchor->hwnd);
            return;
        }
    }
    setFullscreenOwner(window, NULL);
}

static BOOL panelMayActivate(CraWindow *w) {
    return !w->panel || ((w->panelOptions & CraPanelCanBecomeKey) &&
           (!(w->panelOptions & CraPanelNonactivating) || craForegroundApplicationWindow()));
}

static BOOL isTopmost(HWND hwnd) {
    return (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
}

static void updateWindowLevel(CraWindow *w) {
    const HWND parent = w->attachedParent;
    // Above attachments inherit the HWND owner's band. Below attachments must
    // stay in their parent's band so they can be placed immediately behind it.
    const BOOL floating = (w->attachedOrder >= 0 && w->floatingLevel) ||
                          (parent && isTopmost(parent));
    if (floating != isTopmost(w->hwnd)) {
        SetWindowPos(w->hwnd, floating ? HWND_TOPMOST : HWND_NOTOPMOST,
                     0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    }
}

void craWindowSetFloatingLevel(CraWindow *w, int floating) {
    if (!w || w->closing || w->floatingLevel == !!floating) return;
    w->floatingLevel = !!floating;
    updateWindowLevel(w);
}

// A pure owner move cannot change sibling order, level, or visibility. Move
// attached windows without replaying the desktop z-order for every drag step.
static void moveAttachedWindows(CraWindow *parent, int dx, int dy) {
    if (!parent || parent->closing || parent->orderingAttached || (!dx && !dy)) return;
    const HWND owner = parent->hwnd;
    size_t count = 0;
    for (CraWindow *child = windows; child; child = child->next)
        if (child->attachedParent == owner) ++count;
    if (!count) return;
    HWND *children = calloc(count, sizeof(*children));
    if (!children) return;
    size_t index = 0;
    for (CraWindow *child = windows; child; child = child->next)
        if (child->attachedParent == owner) children[index++] = child->hwnd;
    parent->orderingAttached = TRUE;
    for (index = 0; index < count; ++index) {
        CraWindow *anchor = findApplicationWindow(owner);
        CraWindow *child = findApplicationWindow(children[index]);
        if (anchor != parent || anchor->closing) break;
        if (!child || child->closing || child->attachedParent != owner) continue;
        RECT frame;
        if (GetWindowRect(child->hwnd, &frame))
            SetWindowPos(child->hwnd, NULL, frame.left + dx, frame.top + dy, 0, 0,
                         SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    }
    if (findApplicationWindow(owner) == parent) parent->orderingAttached = FALSE;
    free(children);
}

static void orderAttachedWindows(CraWindow *parent, int dx, int dy) {
    if (!parent || parent->closing || parent->orderingAttached) return;
    const HWND owner = parent->hwnd;
    size_t count = 0;
    for (CraWindow *w = windows; w; w = w->next)
        if (w->attachedParent == owner) ++count;
    if (!count) return;
    HWND *children = calloc(count, sizeof(*children));
    if (!children) return;
    size_t index = 0;
    // Preserve the siblings' actual front-to-back order. The windows list is
    // creation order, and replaying it here undoes explicit sibling ordering.
    for (HWND hwnd = GetTopWindow(NULL); hwnd && index < count; hwnd = GetWindow(hwnd, GW_HWNDNEXT)) {
        CraWindow *child = findApplicationWindow(hwnd);
        if (child && child->attachedParent == owner) children[index++] = hwnd;
    }
    count = index;
    parent->orderingAttached = TRUE;

    /* Position changes call our window procedure synchronously. Resolve each
       handle again in case the AppKit callback detached or closed a sibling. */
    for (size_t pass = 0; pass < 2; ++pass) {
      for (size_t position = 0; position < count; ++position) {
        index = pass == 0 ? position : count - 1 - position;
        CraWindow *anchor = findApplicationWindow(owner);
        CraWindow *child = findApplicationWindow(children[index]);
        if (anchor != parent || anchor->closing) break;
        if (!child || child->closing || child->attachedParent != owner) continue;
        // Above siblings are inserted immediately above the owner; below
        // siblings are inserted immediately below it, so replay them in the
        // opposite direction to preserve each group's front-to-back order.
        if ((pass == 0) != (child->attachedOrder > 0)) continue;

        const HWND hwnd = child->hwnd;
        updateWindowLevel(child);
        child = findApplicationWindow(hwnd);
        if (!child || child->closing || child->attachedParent != owner) continue;
        if (findApplicationWindow(owner) != parent || parent->closing) break;
        UINT flags = SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
        const BOOL visible = IsWindowVisible(owner) && !IsIconic(owner) &&
                             !child->activationSuppressed && !child->applicationHidden;
        if (visible != !!IsWindowVisible(hwnd))
            flags |= visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW;

        RECT frame = {0};
        if ((!dx && !dy) || !GetWindowRect(hwnd, &frame)) flags |= SWP_NOMOVE;
        HWND after = child->attachedOrder < 0 ? owner : GetWindow(owner, GW_HWNDPREV);
        const BOOL floatsAboveOwner = child->attachedOrder > 0 &&
            isTopmost(hwnd) && !isTopmost(owner);
        if (floatsAboveOwner || after == hwnd || GetWindow(hwnd, GW_HWNDPREV) == after)
            flags |= SWP_NOZORDER;
        if ((flags & SWP_NOMOVE) && (flags & SWP_NOZORDER) &&
            !(flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW))) continue;
        SetWindowPos(hwnd, after ? after : HWND_TOP, frame.left + dx, frame.top + dy, 0, 0, flags);
      }
    }
    if (findApplicationWindow(owner) == parent) parent->orderingAttached = FALSE;
    free(children);
}

int craWindowOrderRelative(void *window, void *relative, int order) {
    CraWindow *child = findApplicationWindow((HWND)window);
    CraWindow *sibling = findApplicationWindow((HWND)relative);
    if (!child || !sibling || child == sibling || child->closing || sibling->closing ||
        !IsWindowVisible(child->hwnd) || !IsWindowVisible(sibling->hwnd) ||
        !child->attachedParent || child->attachedParent != sibling->attachedParent ||
        child->attachedOrder != sibling->attachedOrder || (order != 1 && order != -1) ||
        isTopmost(child->hwnd) != isTopmost(sibling->hwnd)) return 0;
    CraWindow *parent = findApplicationWindow(child->attachedParent);
    if (!parent || parent->closing || parent->orderingAttached) return 0;
    const HWND owner = parent->hwnd;
    HWND hwnd = child->hwnd;
    HWND after = order > 0 ? GetWindow(sibling->hwnd, GW_HWNDPREV) : sibling->hwnd;
    if (after == hwnd || GetWindow(hwnd, GW_HWNDPREV) == after) return 1;
    parent->orderingAttached = TRUE;
    BOOL ok = SetWindowPos(hwnd, after ? after : HWND_TOP, 0, 0, 0, 0,
                           SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    if (findApplicationWindow(owner) == parent) parent->orderingAttached = FALSE;
    return ok != 0;
}

int craWindowSetAttachment(void *window, void *parent, int order) {
    HWND hwnd = (HWND)window, owner = (HWND)parent;
    CraWindow *child = findApplicationWindow(hwnd);
    CraWindow *parentWindow = findApplicationWindow(owner);
    if (!child || (owner && (!parentWindow || parentWindow->closing)) ||
        (owner && order != 1 && order != -1) || (!owner && order != 0)) return 0;
    for (CraWindow *w = parentWindow; w; w = findApplicationWindow(w->attachedParent))
        if (w == child) return 0;

    /* Windows constrains HWND-owned popups to the front of their owner. A
       below attachment uses the desktop z-order with the same lifecycle. */
    HWND nativeOwner = order > 0 ? owner : NULL;
    if (!setNativeWindowOwner(hwnd, nativeOwner)) return 0;
    child = findApplicationWindow(hwnd);
    if (!child) return 0;
    child->attachedParent = owner;
    child->attachedOrder = order;
    child->fullscreenOwner = NULL;
    if (owner) child->requestedVisible = TRUE;
    updateWindowLevel(child);
    orderAttachedWindows(findApplicationWindow(owner), 0, 0);
    return 1;
}

struct ApplicationWindowVisit {
    CraApplicationWindowVisitor visit;
    void *context;
};

static BOOL CALLBACK visitApplicationWindow(HWND hwnd, LPARAM parameter) {
    struct ApplicationWindowVisit *request = (struct ApplicationWindowVisit *)parameter;
    if (findApplicationWindow(hwnd)) {
        request->visit(request->context, hwnd, IsWindowVisible(hwnd) && !IsIconic(hwnd));
    }
    return TRUE;
}

void craVisitApplicationWindows(CraApplicationWindowVisitor visit, void *context) {
    struct ApplicationWindowVisit request = {visit, context};
    if (visit) EnumWindows(visitApplicationWindow, (LPARAM)&request);
}

typedef HRESULT (WINAPI *CraGetDwmAttribute)(HWND, DWORD, PVOID, DWORD);

struct VisibleWindowVisit {
    CraApplicationWindowVisitor visit;
    void *context;
    unsigned options;
    CraGetDwmAttribute getAttribute;
};

static BOOL CALLBACK visitVisibleWindow(HWND hwnd, LPARAM parameter) {
    struct VisibleWindowVisit *request = (struct VisibleWindowVisit *)parameter;
    if (!(request->options & 1) && !findApplicationWindow(hwnd)) return TRUE;
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return TRUE;
    DWORD cloaked = 0;
    if (request->getAttribute &&
        SUCCEEDED(request->getAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked)))) {
        // Shell-cloaked windows can be on another virtual desktop. Windows
        // cloaked by the app or inherited from a hidden owner stay invisible.
        if (request->options & 16) cloaked &= ~DWM_CLOAKED_SHELL;
        if (cloaked) return TRUE;
    }
    request->visit(request->context, hwnd, 1);
    return TRUE;
}

int craVisitVisibleWindowNumbers(unsigned options, CraApplicationWindowVisitor visit, void *context) {
    if (!visit) return 0;
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    struct VisibleWindowVisit request = {visit, context, options,
        dwm ? (CraGetDwmAttribute)GetProcAddress(dwm, "DwmGetWindowAttribute") : NULL};
    BOOL result = EnumWindows(visitVisibleWindow, (LPARAM)&request);
    if (dwm) FreeLibrary(dwm);
    return result != FALSE;
}

static IVirtualDesktopManager *openVirtualDesktopManager(BOOL *uninitialize) {
    const HRESULT apartment = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    *uninitialize = SUCCEEDED(apartment);
    if (!*uninitialize && apartment != RPC_E_CHANGED_MODE) return NULL;
    IVirtualDesktopManager *manager = NULL;
    if (FAILED(CoCreateInstance(&CLSID_VirtualDesktopManager, NULL, CLSCTX_INPROC_SERVER,
                                &IID_IVirtualDesktopManager, (void **)&manager))) return NULL;
    return manager;
}

int craWindowIsOnActiveDesktop(void *window) {
    const HWND hwnd = (HWND)window;
    if (!findApplicationWindow(hwnd)) return -1;
    BOOL uninitialize;
    IVirtualDesktopManager *manager = openVirtualDesktopManager(&uninitialize);
    HRESULT result = E_FAIL;
    BOOL active = FALSE;
    if (manager) {
        result = manager->lpVtbl->IsWindowOnCurrentVirtualDesktop(manager, hwnd, &active);
        manager->lpVtbl->Release(manager);
    }
    if (uninitialize) CoUninitialize();
    if (SUCCEEDED(result)) return active != FALSE;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) &&
        (cloaked & DWM_CLOAKED_SHELL)) return 0;
    return -1;
}

static BOOL activeDesktopOfWindow(IVirtualDesktopManager *manager, HWND hwnd, GUID *desktop) {
    BOOL current = FALSE;
    return hwnd && SUCCEEDED(manager->lpVtbl->IsWindowOnCurrentVirtualDesktop(manager, hwnd, &current)) && current &&
        SUCCEEDED(manager->lpVtbl->GetWindowDesktopId(manager, hwnd, desktop)) &&
        !IsEqualGUID(desktop, &GUID_NULL);
}

// Public Windows APIs identify virtual desktops through a top-level window.
// The foreground HWND is only a reference. Only the Cra window is moved.
static BOOL moveWindowToActiveDesktop(CraWindow *window) {
    const HWND hwnd = window->hwnd;
    BOOL uninitialize;
    IVirtualDesktopManager *manager = openVirtualDesktopManager(&uninitialize);
    BOOL placed = TRUE;
    if (manager) {
        BOOL current = FALSE;
        if (SUCCEEDED(manager->lpVtbl->IsWindowOnCurrentVirtualDesktop(manager, hwnd, &current)) && !current) {
            GUID desktop;
            BOOL found = activeDesktopOfWindow(manager, GetForegroundWindow(), &desktop);
            for (CraWindow *reference = windows; !found && reference; reference = reference->next) {
                if (reference != window && !reference->closing && IsWindowVisible(reference->hwnd))
                    found = activeDesktopOfWindow(manager, reference->hwnd, &desktop);
            }
            placed = found && findApplicationWindow(hwnd) == window &&
                SUCCEEDED(manager->lpVtbl->MoveWindowToDesktop(manager, hwnd, &desktop));
        }
        manager->lpVtbl->Release(manager);
    } else {
        placed = craWindowIsOnActiveDesktop(hwnd) != 0;
    }
    if (uninitialize) CoUninitialize();
    return placed;
}

struct DesktopWindowVisit {
    CraDesktopWindowVisitor visit;
    void *context;
    CraGetDwmAttribute getAttribute;
};

static BOOL CALLBACK visitDesktopWindow(HWND hwnd, LPARAM parameter) {
    const struct DesktopWindowVisit *request = (struct DesktopWindowVisit *)parameter;
    RECT bounds;
    DWORD pid = 0, cloaked = 0, affinity = WDA_NONE;
    if (!GetWindowThreadProcessId(hwnd, &pid) || !GetWindowRect(hwnd, &bounds)) return TRUE;
    BOOL visible = IsWindowVisible(hwnd) && !IsIconic(hwnd);
    if (request->getAttribute && visible) {
        if (SUCCEEDED(request->getAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked)
            visible = FALSE;
        RECT frame;
        if (SUCCEEDED(request->getAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &frame, sizeof(frame))))
            bounds = frame;
    }
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    WCHAR cls[96] = {0};
    GetClassNameW(hwnd, cls, ARRAYSIZE(cls));
    int layer = (style & WS_EX_TOPMOST) ? 3 : 0;
    if (!wcscmp(cls, L"Progman") || !wcscmp(cls, L"WorkerW")) layer = -1;
    else if (!wcscmp(cls, L"Shell_TrayWnd") || !wcscmp(cls, L"Shell_SecondaryTrayWnd")) layer = 20;
    BYTE alpha = 255;
    DWORD flags = 0;
    if ((style & WS_EX_LAYERED) && (!GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags) || !(flags & LWA_ALPHA)))
        alpha = 255;
    const BOOL shared = !GetWindowDisplayAffinity(hwnd, &affinity) || affinity == WDA_NONE;
    CraDesktopWindowInfo info = {hwnd, pid, bounds.left, bounds.top, bounds.right, bounds.bottom,
                                layer, visible && !IsRectEmpty(&bounds), shared, (double)alpha / 255.0};
    request->visit(request->context, &info);
    return TRUE;
}

int craVisitDesktopWindows(CraDesktopWindowVisitor visit, void *context) {
    if (!visit) return 0;
    HMODULE dwm = LoadLibraryExW(L"dwmapi.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    struct DesktopWindowVisit request = {visit, context,
        dwm ? (CraGetDwmAttribute)GetProcAddress(dwm, "DwmGetWindowAttribute") : NULL};
    BOOL ok = EnumWindows(visitDesktopWindow, (LPARAM)&request);
    if (dwm) FreeLibrary(dwm);
    return ok != FALSE;
}

// Z-order and monitor rectangles use the same physical coordinates as DWM.
// Unknown alpha or a failed region query must never hide a visible Cra window.
struct WindowOcclusion {
    HWND handle;
    BOOL visible;
};

struct WindowOcclusionVisit {
    struct WindowOcclusion *windows;
    size_t count;
    HRGN remaining, shape, exposed;
};

static BOOL CALLBACK collectMonitorRegion(HMONITOR monitor, HDC dc, RECT *rect, LPARAM parameter) {
    HRGN monitorRegion = CreateRectRgnIndirect(rect);
    if (!monitorRegion) return FALSE;
    const int result = CombineRgn((HRGN)parameter, (HRGN)parameter, monitorRegion, RGN_OR);
    DeleteObject(monitorRegion);
    return result != ERROR;
}

static BOOL windowCoversPixels(HWND hwnd, const CraWindow *window) {
    if (window && (window->desktopBackdrop || window->transparentClient)) return FALSE;
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if (style & WS_EX_TRANSPARENT) return FALSE;
    if (!(style & WS_EX_LAYERED)) return TRUE;
    BYTE alpha = 0;
    DWORD flags = 0;
    // A per-pixel alpha window has no uniform opacity we can rely on.
    return GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags) &&
        (flags & LWA_ALPHA) && !(flags & LWA_COLORKEY) && alpha == 255;
}

static BOOL CALLBACK visitWindowOcclusion(HWND hwnd, LPARAM parameter) {
    struct WindowOcclusionVisit *request = (struct WindowOcclusionVisit *)parameter;
    if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return TRUE;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) return TRUE;
    struct WindowOcclusion *own = NULL;
    for (size_t i = 0; i < request->count; ++i) {
        if (request->windows[i].handle == hwnd) { own = &request->windows[i]; break; }
    }
    RECT outer, bounds;
    if (!GetWindowRect(hwnd, &outer)) {
        if (own) own->visible = TRUE;
        return TRUE;
    }
    if (FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds)))) bounds = outer;
    if (IsRectEmpty(&bounds)) return TRUE;

    if (!SetRectRgn(request->exposed, bounds.left, bounds.top, bounds.right, bounds.bottom)) {
        if (own) own->visible = TRUE;
        return TRUE;
    }
    if (own) {
        // AppKit considers a window visible when even part of its bounds is exposed.
        own->visible = CombineRgn(request->exposed, request->exposed, request->remaining, RGN_AND) != NULLREGION;
    }
    if (!windowCoversPixels(hwnd, own ? findApplicationWindow(hwnd) : NULL)) return TRUE;

    if (!SetRectRgn(request->exposed, bounds.left, bounds.top, bounds.right, bounds.bottom)) return TRUE;
    const int shape = GetWindowRgn(hwnd, request->shape);
    if (shape == NULLREGION) return TRUE;
    if (shape != ERROR) {
        if (OffsetRgn(request->shape, outer.left, outer.top) == ERROR ||
            CombineRgn(request->exposed, request->exposed, request->shape, RGN_AND) == ERROR)
            return TRUE;
    }
    CombineRgn(request->remaining, request->remaining, request->exposed, RGN_DIFF);
    return TRUE;
}

int craVisitWindowOcclusion(CraApplicationWindowVisitor visit, void *context) {
    if (!visit || !windowCount) return 0;
    struct WindowOcclusion *tracked = calloc(windowCount, sizeof(*tracked));
    if (!tracked) return 0;
    size_t count = 0;
    for (CraWindow *w = windows; w; w = w->next) tracked[count++].handle = w->hwnd;
    struct WindowOcclusionVisit request = {
        tracked, count, CreateRectRgn(0, 0, 0, 0), CreateRectRgn(0, 0, 0, 0), CreateRectRgn(0, 0, 0, 0)
    };
    const BOOL valid = request.remaining && request.shape && request.exposed &&
        (sessionLockState == 1 ||
         (EnumDisplayMonitors(NULL, NULL, collectMonitorRegion, (LPARAM)request.remaining) &&
          EnumWindows(visitWindowOcclusion, (LPARAM)&request)));
    if (valid) {
        for (size_t i = 0; i < count; ++i)
            visit(context, tracked[i].handle, tracked[i].visible);
    }
    if (request.remaining) DeleteObject(request.remaining);
    if (request.shape) DeleteObject(request.shape);
    if (request.exposed) DeleteObject(request.exposed);
    free(tracked);
    return valid;
}

struct WindowPointHit {
    POINT point;
    HWND below, result;
    HRGN region;
    BOOL eligible;
};

static BOOL CALLBACK hitWindowBelow(HWND hwnd, LPARAM parameter) {
    struct WindowPointHit *hit = (struct WindowPointHit *)parameter;
    if (!hit->eligible) {
        if (hwnd == hit->below) hit->eligible = TRUE;
        return TRUE;
    }
    if (!IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd) || IsIconic(hwnd) || hwnd == GetShellWindow()) return TRUE;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) return TRUE;
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if (style & WS_EX_TRANSPARENT) return TRUE;
    if (style & WS_EX_LAYERED) {
        BYTE alpha = 255;
        DWORD flags = 0;
        if (GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags) && (flags & LWA_ALPHA) && !alpha) return TRUE;
    }
    RECT frame;
    if (!GetWindowRect(hwnd, &frame) || !PtInRect(&frame, hit->point)) return TRUE;
    if (hit->region && GetWindowRgn(hwnd, hit->region) != ERROR &&
        !PtInRegion(hit->region, hit->point.x - frame.left, hit->point.y - frame.top)) return TRUE;
    hit->result = hwnd;
    return FALSE;
}

void *craWindowAtPoint(int32_t x, int32_t y, void *below) {
    const POINT point = {x, y};
    if (!below) {
        const HWND window = GetAncestor(WindowFromPoint(point), GA_ROOT);
        return window != GetDesktopWindow() && window != GetShellWindow() ? window : NULL;
    }
    struct WindowPointHit hit = {point, (HWND)below, NULL, CreateRectRgn(0, 0, 0, 0), FALSE};
    EnumWindows(hitWindowBelow, (LPARAM)&hit);
    if (hit.region) DeleteObject(hit.region);
    return hit.result;
}

static const DWORD occlusionEventRanges[][2] = {
    {EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND},
    {EVENT_SYSTEM_MOVESIZEEND, EVENT_SYSTEM_MOVESIZEEND},
    {EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND},
    {EVENT_SYSTEM_DESKTOPSWITCH, EVENT_SYSTEM_DESKTOPSWITCH},
    {EVENT_OBJECT_DESTROY, EVENT_OBJECT_REORDER},
    {EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE},
    {EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED},
};
static __declspec(thread) HWINEVENTHOOK occlusionHooks[ARRAYSIZE(occlusionEventRanges)];

static void CALLBACK windowOcclusionEvent(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG object,
                                          LONG child, DWORD thread, DWORD timestamp) {
    if (!occlusionInvalidation) return;
    if (event >= EVENT_OBJECT_DESTROY) {
        if (!hwnd || object != OBJID_WINDOW || child != CHILDID_SELF) return;
        HWND root = GetAncestor(hwnd, GA_ROOT);
        if (root != hwnd && (root || event != EVENT_OBJECT_DESTROY)) return;
    }
    occlusionInvalidation();
}

void craSetWindowOcclusionInvalidation(CraWindowOcclusionInvalidation invalidate) {
    if (!!invalidate == !!occlusionInvalidation) return;
    occlusionInvalidation = invalidate;
    for (size_t i = 0; i < ARRAYSIZE(occlusionHooks); ++i) {
        if (invalidate) {
            occlusionHooks[i] = SetWinEventHook(occlusionEventRanges[i][0], occlusionEventRanges[i][1],
                                               NULL, windowOcclusionEvent, 0, 0, WINEVENT_OUTOFCONTEXT);
        } else if (occlusionHooks[i]) {
            UnhookWinEvent(occlusionHooks[i]);
            occlusionHooks[i] = NULL;
        }
    }
    if (invalidate) craSessionLockState();
}

void *craForegroundApplicationWindow(void) {
    HWND foreground = GetForegroundWindow();
    if (!foreground || GetActiveWindow() != foreground) return NULL;
    // Include native dialogs owned by a Cra window, without treating an
    // unrelated HWND in the process as one of the app's windows.
    for (HWND hwnd = foreground; hwnd; hwnd = GetWindow(hwnd, GW_OWNER)) {
        if (findApplicationWindow(hwnd) && IsWindowVisible(hwnd) && !IsIconic(hwnd)) return hwnd;
    }
    return NULL;
}

int craActivateApplicationWindow(void *requested) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->closing || !IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd) ||
        !panelMayActivate(window)) return 0;
    if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    if (!findApplicationWindow(hwnd)) return 0;
    return SetForegroundWindow(hwnd);
}

int craBlockWindowInput(void *requested) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->closing || window->modalInputBlocks == UINT_MAX) return 0;
    if (++window->modalInputBlocks == 1) {
        window->wasEnabledBeforeModal = IsWindowEnabled(hwnd);
        if (window->wasEnabledBeforeModal) EnableWindow(hwnd, FALSE);
    }
    return findApplicationWindow(hwnd) == window;
}

void craUnblockWindowInput(void *requested) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->modalInputBlocks == 0) return;
    if (--window->modalInputBlocks == 0 && window->wasEnabledBeforeModal && !window->closing)
        EnableWindow(hwnd, TRUE);
}

int craSetApplicationWindowMenu(void *requested, void *menu) {
    HWND hwnd = (HWND)requested;
    CraWindow *window = findApplicationWindow(hwnd);
    if (!window || window->closing || !SetMenu(hwnd, (HMENU)menu)) return 0;
    DrawMenuBar(hwnd);
    return 1;
}

static BOOL keyPressed(UINT key) { return (GetKeyState(key) & 0x8000) != 0; }

static uint32_t appModifierFlags(BOOL (*pressed)(UINT)) {
    uint32_t flags = 0;
    const BOOL control = pressed(VK_CONTROL), alt = pressed(VK_MENU);
    const BOOL altGr = control && pressed(VK_RMENU);
    if (GetKeyState(VK_CAPITAL) & 1) flags |= 1u << 16;
    if (pressed(VK_SHIFT)) flags |= 1u << 17;
    if (alt && !altGr) flags |= 1u << 19;
    if (control && !altGr) flags |= 1u << 20;
    return flags;
}

static BOOL physicalKeyPressed(UINT key) { return GetAsyncKeyState((int)key) < 0; }

uint32_t craCurrentInputModifiers(void) { return appModifierFlags(physicalKeyPressed); }

uint32_t craPressedMouseButtons(void) {
    const BOOL swapped = GetSystemMetrics(SM_SWAPBUTTON) != 0;
    const UINT buttons[] = {swapped ? VK_RBUTTON : VK_LBUTTON, swapped ? VK_LBUTTON : VK_RBUTTON,
                            VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2};
    uint32_t mask = 0;
    for (unsigned index = 0; index < ARRAYSIZE(buttons); ++index) {
        if (physicalKeyPressed(buttons[index])) mask |= 1u << index;
    }
    return mask;
}

static void addInputMetadata(CraHostEvent *event) {
    event->eventAge = (GetTickCount() - (DWORD)GetMessageTime()) / 1000.0;
    event->keyModifiers = appModifierFlags(keyPressed);
}

static CraHostEvent eventFor(HWND hwnd, enum CraEvent kind) {
    CraHostEvent e = {0};
    RECT client;
    POINT bottomLeft;
    e.kind = kind;
    e.scale = GetDpiForWindow(hwnd) / 96.0;
    if (e.scale <= 0) e.scale = 1;
    GetClientRect(hwnd, &client);
    bottomLeft.x = 0;
    bottomLeft.y = client.bottom;
    ClientToScreen(hwnd, &bottomLeft);
    e.width = client.right / e.scale;
    e.height = client.bottom / e.scale;
    e.screenX = bottomLeft.x / e.scale;
    e.screenY = (GetSystemMetrics(SM_CYSCREEN) - bottomLeft.y) / e.scale;
    e.shift = keyPressed(VK_SHIFT);
    e.visible = IsWindowVisible(hwnd) && !IsIconic(hwnd);
    e.active = e.visible && GetForegroundWindow() == hwnd;
    return e;
}

static int emitAt(CraWindow *w, enum CraEvent kind, POINT p, double dx, double dy, uint16_t button) {
    CraHostEvent e = eventFor(w->hwnd, kind);
    addInputMetadata(&e);
    e.x = p.x / e.scale;
    e.y = e.height - p.y / e.scale;
    e.wheelX = dx;
    e.wheelY = dy;
    e.pointerButton = button;
    return w->callback(w, &e, w->context);
}

static void watchPointerLeave(CraWindow *window) {
    if (window->tracking) return;
    TRACKMOUSEEVENT track = {sizeof(track), TME_LEAVE, window->hwnd, 0};
    window->tracking = TrackMouseEvent(&track);
}

static void setCursorKind(int kind) {
    if (kind != CraCursorApplied) craApplyCursor(craBuiltinCursor((enum CraCursor)kind));
}

void *craBuiltinCursor(enum CraCursor shape) {
    LPCWSTR resource = IDC_ARROW;
    switch (shape) {
    case CraHorizontalResize: resource = IDC_SIZEWE; break;
    case CraVerticalResize: resource = IDC_SIZENS; break;
    case CraIBeam: resource = IDC_IBEAM; break;
    case CraPointingHand: resource = IDC_HAND; break;
    case CraCrosshair: resource = IDC_CROSS; break;
    case CraDiagonalDown: resource = IDC_SIZENWSE; break;
    case CraDiagonalUp: resource = IDC_SIZENESW; break;
    default: break;
    }
    return LoadCursorW(NULL, resource);
}

void craApplyCursor(void *cursor) {
    if (cursor) SetCursor((HCURSOR)cursor);
}

void *craCurrentSystemCursor(int32_t *x, int32_t *y) {
    CURSORINFO info = {.cbSize = sizeof(info)};
    if (!GetCursorInfo(&info) || !(info.flags & CURSOR_SHOWING)) return NULL;
    if (x) *x = info.ptScreenPos.x;
    if (y) *y = info.ptScreenPos.y;
    return info.hCursor;
}

static uint16_t appKeyCode(UINT key, LPARAM details, HKL layout) {
    UINT scan = ((uint32_t)details >> 16) & 0xff;
    if (scan && ((uint32_t)details & (1u << 24))) scan |= 0xe000;
    if (!scan) scan = MapVirtualKeyExW(key, MAPVK_VK_TO_VSC_EX, layout);
    for (uint16_t code = 0; scan && code < ARRAYSIZE(craWindowsMacKeyScans); ++code) {
        if (craWindowsMacKeyScans[code] == scan) return code;
    }
    return UINT16_MAX;
}

static WCHAR appSpecialCharacter(UINT key) {
    if (key >= VK_F1 && key <= VK_F24) return (WCHAR)(0xf704 + key - VK_F1);
    switch (key) {
    case VK_LEFT: return 0xf702;
    case VK_RIGHT: return 0xf703;
    case VK_UP: return 0xf700;
    case VK_DOWN: return 0xf701;
    case VK_INSERT: return 0xf727;
    case VK_DELETE: return 0xf728;
    case VK_HOME: return 0xf729;
    case VK_END: return 0xf72b;
    case VK_PRIOR: return 0xf72c;
    case VK_NEXT: return 0xf72d;
    case VK_BACK: return 0x7f;
    case VK_ESCAPE: return 0x1b;
    case VK_RETURN: return 0xd;
    case VK_TAB: return 0x9;
    default: return 0;
    }
}

static void keyText(UINT key, UINT scan, const BYTE *state, HKL layout, WCHAR *text) {
    const UINT preserveKeyboardState = 1u << 2;
    const int length = ToUnicodeEx(key, scan, state, text, 7, preserveKeyboardState, layout);
    text[length > 0 && length <= 7 ? length : 0] = 0;
}

static int routeWindowKey(CraWindow *window, UINT message, UINT key, LPARAM details, BOOL ownedFullscreenKey) {
    HWND hwnd = window->hwnd;
    // Leave input for native edit controls, hosted Chromium, IME and system
    // shortcuts with their actual receiver.
    if (window->creating || window->closing || GetForegroundWindow() != hwnd ||
        (!ownedFullscreenKey && GetFocus() != hwnd) ||
        key == VK_PACKET || key == VK_PROCESSKEY || keyPressed(VK_LWIN) || keyPressed(VK_RWIN)) return 0;
    const BOOL control = keyPressed(VK_CONTROL), alt = keyPressed(VK_MENU);
    const BOOL altGr = control && keyPressed(VK_RMENU);
    const BOOL modifier = key == VK_SHIFT || key == VK_CONTROL || key == VK_MENU || key == VK_CAPITAL;
    if (!modifier && (altGr || (alt && !control && (key == VK_F4 || key == VK_SPACE || key == VK_TAB)))) return 0;
    const BOOL down = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
    const BOOL repeated = down && ((uint32_t)details & (1u << 30));
    if (modifier && repeated) return 0;
    const HKL layout = GetKeyboardLayout(0);
    CraHostEvent event = eventFor(hwnd, modifier ? CraFlagsChanged : down ? CraKeyDown : CraKeyUp);
    addInputMetadata(&event);
    event.keyCode = appKeyCode(key, details, layout);
    event.keyRepeat = repeated;
    const BOOL extended = ((uint32_t)details & (1u << 24)) != 0;
    if ((key >= VK_LEFT && key <= VK_DOWN) || (key >= VK_NUMPAD0 && key <= VK_DIVIDE) ||
        key == VK_CLEAR || (key == VK_RETURN && extended) ||
        (!extended && (key == VK_INSERT || key == VK_DELETE || (key >= VK_PRIOR && key <= VK_HOME)))) {
        event.keyModifiers |= 1u << 21;
    }
    // Ordinary Win32 messages do not report the hardware Fn modifier.
    const DWORD messagePos = GetMessagePos();
    POINT cursor = { GET_X_LPARAM(messagePos), GET_Y_LPARAM(messagePos) };
    if (ScreenToClient(hwnd, &cursor)) {
        event.x = cursor.x / event.scale;
        event.y = event.height - cursor.y / event.scale;
    }

    WCHAR text[8] = {0}, unmodified[8] = {0};
    BYTE state[256] = {0};
    if (!modifier) {
        text[0] = unmodified[0] = appSpecialCharacter(key);
        const UINT scan = ((uint32_t)details >> 16) & 0xff;
        if (!text[0] && GetKeyboardState(state)) {
            keyText(key, scan, state, layout, text);
            state[VK_CONTROL] = state[VK_LCONTROL] = state[VK_RCONTROL] = 0;
            state[VK_MENU] = state[VK_LMENU] = state[VK_RMENU] = 0;
            keyText(key, scan, state, layout, unmodified);
        }
        if (down && control && !repeated && (!window->panel || GetMenu(hwnd))) {
            const BYTE empty[256] = {0};
            WCHAR base[8] = {0};
            keyText(key, scan, empty, layout, base);
            if (base[0] >= 0x20 && base[0] != 0x7f && !base[1]) event.menuKey = base[0];
        }
        event.keyCharacters = (const uint16_t *)text;
        event.keyUnmodified = (const uint16_t *)unmodified;
    }
    return window->callback(window, &event, window->context);
}

// Chromium's focused child HWND shares the app UI thread, but its key
// messages never reach the owner's WndProc. Route bare F11 to that owner's
// menu before dispatch, leaving every other key with its native receiver.
static LRESULT CALLBACK forwardFullscreenKey(int code, WPARAM operation, LPARAM parameter) {
    if (code == HC_ACTION && operation == PM_REMOVE && !forwardingFullscreenKey) {
        MSG *message = (MSG *)parameter;
        if (message && message->message == WM_KEYDOWN && message->wParam == VK_F11 &&
            message->hwnd && message->hwnd == GetFocus() && !keyPressed(VK_SHIFT) &&
            !keyPressed(VK_CONTROL) && !keyPressed(VK_MENU)) {
            HWND owner = GetAncestor(message->hwnd, GA_ROOT);
            if (owner && owner != message->hwnd && IsChild(owner, message->hwnd)) {
                CraWindow *window = findApplicationWindow(owner);
                if (window) {
                    forwardingFullscreenKey = TRUE;
                    if (routeWindowKey(window, message->message, VK_F11, message->lParam, TRUE))
                        message->message = WM_NULL;
                    forwardingFullscreenKey = FALSE;
                }
            }
        }
    }
    return CallNextHookEx(NULL, code, operation, parameter);
}

static unsigned captionCapabilities(CraWindow *window) {
    if (!window->captionConfigured && !window->panel) return 7;
    const unsigned style = window->captionConfigured ? window->captionStyle : window->panelOptions;
    unsigned capabilities = 0;
    if (style & CraPanelClosable) capabilities |= 1u << CraCaptionClose;
    if (style & CraPanelMinimizable) capabilities |= 1u << CraCaptionMinimize;
    if (style & CraPanelResizable) capabilities |= 1u << CraCaptionZoom;
    return capabilities;
}

static BOOL allowsCaptionAction(CraWindow *window, unsigned control) {
    const unsigned mask = 1u << control;
    return !window->closing && (captionCapabilities(window) & ~window->captionDisabled & mask);
}

static LRESULT captionButtonHit(CraWindow *w, POINT point) {
    if (!(GetWindowLongPtrW(w->hwnd, GWL_STYLE) & WS_SYSMENU)) return HTNOWHERE;
    TITLEBARINFOEX title = {.cbSize = sizeof(title)};
    SendMessageW(w->hwnd, WM_GETTITLEBARINFOEX, 0, (LPARAM)&title);
    const unsigned indices[] = {5, 2, 3};
    const LRESULT hits[] = {HTCLOSE, HTMINBUTTON, HTMAXBUTTON};
    const unsigned available = captionCapabilities(w) & ~(w->captionHidden | w->captionDisabled);
    for (unsigned button = 0; button < ARRAYSIZE(indices); ++button) {
        const unsigned index = indices[button];
        if ((available & (1u << button)) &&
            !(title.rgstate[index] & (STATE_SYSTEM_UNAVAILABLE | STATE_SYSTEM_INVISIBLE | STATE_SYSTEM_OFFSCREEN)) &&
            PtInRect(&title.rgrect[index], point)) return hits[button];
    }
    return HTNOWHERE;
}

static LRESULT CALLBACK windowProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    CraWindow *w = (CraWindow *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (msg == WM_NCCREATE) {
        w = ((CREATESTRUCTW *)lp)->lpCreateParams;
        w->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)w);
    }
    if (!w) return DefWindowProcW(hwnd, msg, wp, lp);
    if (hasClientCaption(w) && (msg == WM_NCHITTEST || msg == WM_NCMOUSEMOVE ||
        msg == WM_NCMOUSELEAVE || msg == WM_NCLBUTTONDOWN || msg == WM_NCLBUTTONUP)) {
        LRESULT result;
        if (DwmDefWindowProc(hwnd, msg, wp, lp, &result) &&
            (msg != WM_NCHITTEST || (result != HTCLIENT && result != HTCAPTION && result != HTSYSMENU)))
            return result;
    }
    switch (msg) {
    case dragFromApp: {
        if (!w->dragQueued) return 0;
        w->dragQueued = FALSE;
        const int button = GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
        if (w->closing || w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty) ||
            !IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd) || GetForegroundWindow() != hwnd ||
            GetCapture() != (HWND)wp || GetAsyncKeyState(button) >= 0) return 0;
        POINT cursor;
        if (!GetCursorPos(&cursor)) return 0;
        ReleaseCapture();
        if (findApplicationWindow(hwnd) == w && GetForegroundWindow() == hwnd)
            SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(cursor.x, cursor.y));
        return 0;
    }
    case WM_ENTERSIZEMOVE:
        w->inLiveMove = TRUE;
        break;
    case WM_SIZING:
        if (w->inLiveMove && w->paintBuffer.dc) {
            if (SetTimer(hwnd, resizePreviewTimerID, 100, NULL)) w->resizePreview = TRUE;
            else finishResizePreview(w);
        }
        break;
    case WM_EXITSIZEMOVE:
        w->inLiveMove = FALSE;
        finishResizePreview(w);
        break;
    case WM_MOUSEACTIVATE:
        if (w->panel) {
            if (!panelMayActivate(w) || w->attachedOrder < 0) return MA_NOACTIVATE;
            if (w->panelOptions & (CraPanelNonactivating | CraPanelOnlyKeyIfNeeded)) {
                const BOOL nonactivating = (w->panelOptions & CraPanelNonactivating) != 0;
                POINT pointer;
                if (!GetCursorPos(&pointer) || !ScreenToClient(hwnd, &pointer) ||
                    !emitAt(w, CraPanelKeyRequest, pointer, 0, 0, 0)) return MA_NOACTIVATE;
                if (nonactivating && !craActivateApplicationWindow(hwnd)) return MA_NOACTIVATE;
                return MA_ACTIVATE;
            }
        }
        break;
    case WM_GETMINMAXINFO: {
        const LRESULT result = DefWindowProcW(hwnd, msg, wp, lp);
        if (!w->minimumWidth && !w->minimumHeight) return result;
        const UINT dpi = GetDpiForWindow(hwnd);
        RECT client = {0, 0, MulDiv(w->minimumWidth, dpi, USER_DEFAULT_SCREEN_DPI),
                             MulDiv(w->minimumHeight, dpi, USER_DEFAULT_SCREEN_DPI)};
        const DWORD style = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
        const DWORD extended = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        if (adjustContentInsets(w, &client, style, extended, dpi)) {
            MINMAXINFO *sizes = (MINMAXINFO *)lp;
            if (w->minimumWidth) sizes->ptMinTrackSize.x = max(sizes->ptMinTrackSize.x, client.right - client.left);
            if (w->minimumHeight) sizes->ptMinTrackSize.y = max(sizes->ptMinTrackSize.y, client.bottom - client.top);
        }
        return result;
    }
    case WM_NCCALCSIZE:
        if (w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty)) return 0;
        if (hasClientCaption(w)) {
            // Keep the native resize insets and menu. Reclaim only the caption.
            const LRESULT result = DefWindowProcW(hwnd, msg, wp, lp);
            RECT *client = wp ? &((NCCALCSIZE_PARAMS *)lp)->rgrc[0] : (RECT *)lp;
            client->top -= captionHeight(hwnd, GetDpiForWindow(hwnd));
            return result;
        }
        break;
    case WM_NCPAINT:
        if (w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty)) return 0;
        break;
    case WM_NCHITTEST: {
        if (w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty)) return HTCLIENT;
        const BOOL clientCaption = hasClientCaption(w);
        if (!clientCaption && !w->backgroundDraggable) break;
        const POINT screen = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        POINT client = screen;
        if (!ScreenToClient(hwnd, &client)) break;
        const int height = clientCaption ? captionHeight(hwnd, GetDpiForWindow(hwnd)) : 0;
        const BOOL nearCaption = clientCaption && client.y >= -height && client.y < height;
        if (nearCaption) {
            const LRESULT button = captionButtonHit(w, screen);
            if (button != HTNOWHERE) return button;
        }
        const LRESULT hit = DefWindowProcW(hwnd, msg, wp, lp);
        if (hit != HTCLIENT && (!clientCaption || (hit != HTCAPTION && hit != HTSYSMENU))) return hit;
        if (client.y >= 0 && (nearCaption || w->backgroundDraggable) &&
            IsWindowEnabled(hwnd) && emitAt(w, CraCaptionHit, client, 0, 0, 0)) return HTCAPTION;
        return HTCLIENT;
    }
    case WM_SIZE:
        // Resizing can change the layout of the retained area as well as
        // expose new pixels. Invalidate both before rebuilding the surface.
        if (wp != SIZE_MINIMIZED) invalidateHostRect(hwnd, NULL, FALSE);
        /* fall through */
    case WM_MOVE:
    case WM_SHOWWINDOW: {
        if (msg == WM_SHOWWINDOW) markPaintDirty(hwnd);
        CraHostEvent e = eventFor(hwnd, CraGeometry);
        w->callback(w, &e, w->context);
        break;
    }
    case WM_ACTIVATE: {
        // Let Win32 assign default keyboard focus before an AppKit responder takes it.
        const LRESULT result = DefWindowProcW(hwnd, msg, wp, lp);
        w = findApplicationWindow(hwnd);
        if (!w) return result;
        CraHostEvent e = eventFor(hwnd, CraActive);
        e.active = e.visible && LOWORD(wp) != WA_INACTIVE;
        if (hasClientCaption(w)) invalidateHostRect(hwnd, NULL, FALSE);
        w->callback(w, &e, w->context);
        return result;
    }
    case WM_WINDOWPOSCHANGED: {
        const WINDOWPOS *position = (const WINDOWPOS *)lp;
        RECT bounds;
        int dx = 0, dy = 0;
        if (!IsIconic(hwnd) && GetWindowRect(hwnd, &bounds)) {
            if (w->hasScreenOrigin) {
                dx = bounds.left - w->screenOrigin.x;
                dy = bounds.top - w->screenOrigin.y;
            }
            w->screenOrigin = (POINT){bounds.left, bounds.top};
            w->hasScreenOrigin = TRUE;
        }
        if (dx || dy || !(position->flags & SWP_NOZORDER) ||
            (position->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW)) ||
            !(position->flags & SWP_NOSIZE)) {
            const BOOL pureMove = (position->flags & SWP_NOZORDER) &&
                (position->flags & SWP_NOSIZE) &&
                !(position->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW));
            if (pureMove) moveAttachedWindows(w, dx, dy);
            else orderAttachedWindows(w, dx, dy);
            w = findApplicationWindow(hwnd);
            if (!w) break;
        }
        if (!(position->flags & SWP_NOZORDER) && w->attachedParent)
            orderAttachedWindows(findApplicationWindow(w->attachedParent), 0, 0);
        w = findApplicationWindow(hwnd);
        if (w && (position->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW))) {
            CraHostEvent e = eventFor(hwnd, CraGeometry);
            w->callback(w, &e, w->context);
        }
        break;
    }
    case WM_DWMCOMPOSITIONCHANGED:
        w->compositionNeedsRefresh = TRUE;
        invalidateHostRect(hwnd, NULL, FALSE);
        break;
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE:
    case WM_SYSCOLORCHANGE:
    case WM_THEMECHANGED: {
        markPaintDirty(hwnd);
        if (msg == WM_DISPLAYCHANGE && w->fullscreen && !GetPropW(hwnd, hostedFullscreenProperty)) {
            MONITORINFO monitor = {.cbSize = sizeof(monitor)};
            if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
                const RECT r = monitor.rcMonitor;
                SetWindowPos(hwnd, NULL, r.left, r.top, r.right - r.left, r.bottom - r.top, SWP_NOACTIVATE | SWP_NOZORDER);
            }
            w = findApplicationWindow(hwnd);
            if (!w) return 0;
        }
        if (msg == WM_DISPLAYCHANGE || msg == WM_SETTINGCHANGE) {
            CraHostEvent e = eventFor(hwnd, CraDisplayChanged);
            w->callback(w, &e, w->context);
        }
        if (msg != WM_DISPLAYCHANGE) {
            invalidateHostRect(hwnd, NULL, FALSE);
            CraHostEvent e = eventFor(hwnd, CraAppearanceChanged);
            w->callback(w, &e, w->context);
        }
        break;
    }
    case WM_ACTIVATEAPP: {
        CraHostEvent e = eventFor(hwnd, CraApplicationActivation);
        w->callback(w, &e, w->context);
        break;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
    case WM_KEYUP:
    case WM_SYSKEYUP:
        if (routeWindowKey(w, msg, (UINT)wp, lp, FALSE)) return 0;
        break;
    case WM_INITMENUPOPUP:
    case WM_MENUCOMMAND: {
        CraHostEvent e = {0};
        e.kind = msg == WM_INITMENUPOPUP ? CraMenuPopup : CraMenuCommand;
        e.menu = (void *)(msg == WM_INITMENUPOPUP ? wp : lp);
        e.menuIndex = msg == WM_MENUCOMMAND ? (unsigned)wp : 0;
        if (w->callback(w, &e, w->context)) return 0;
        break;
    }
    case WM_DPICHANGED: {
        markPaintDirty(hwnd);
        if (hasClientCaption(w)) w->compositionNeedsRefresh = TRUE;
        RECT *r = (RECT *)lp;
        CraHostEvent e = eventFor(hwnd, CraDisplayChanged);
        w->callback(w, &e, w->context);
        w = findApplicationWindow(hwnd);
        if (!w) return 0;
        MONITORINFO monitor = {.cbSize = sizeof(monitor)};
        if (w->fullscreen && GetMonitorInfoW(MonitorFromRect(r, MONITOR_DEFAULTTONEAREST), &monitor))
            r = &monitor.rcMonitor;
        SetWindowPos(hwnd, NULL, r->left, r->top, r->right-r->left, r->bottom-r->top,
                     SWP_NOACTIVATE | SWP_NOZORDER);
        return 0;
    }
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC screen = BeginPaint(hwnd, &ps);
        if (screen && !IsRectEmpty(&ps.rcPaint)) {
            RECT bounds;
            GetClientRect(hwnd, &bounds);
            // Keep the Win32 resize loop responsive while the edge is moving.
            // The native page follows WM_SIZE. Repaint the Swift chrome at its
            // final size as soon as the edge pauses or the drag ends.
            if (w->resizePreview && w->paintBuffer.dc && !w->compositionNeedsRefresh &&
                bounds.right > 0 && bounds.bottom > 0 &&
                (w->resizeNeedsPaint || w->paintBuffer.width != bounds.right || w->paintBuffer.height != bounds.bottom)) {
                const int previousMode = SetStretchBltMode(screen, COLORONCOLOR);
                const BOOL preview = StretchBlt(screen, 0, 0, bounds.right, bounds.bottom,
                                                w->paintBuffer.dc, 0, 0,
                                                w->paintBuffer.width, w->paintBuffer.height, SRCCOPY);
                if (previousMode) SetStretchBltMode(screen, previousMode);
                if (preview) {
                    w->resizeNeedsPaint = TRUE;
                    EndPaint(hwnd, &ps);
                    return 0;
                }
            }
            // During a native move, Windows may expose pixels without the app
            // changing its content. The bitmap holds client pixels including
            // DWM's black cutouts. The compositor still supplies the backdrop.
            if (w->inLiveMove && w->paintClean && w->paintBuffer.dc &&
                !w->compositionNeedsRefresh &&
                w->paintBuffer.width == bounds.right && w->paintBuffer.height == bounds.bottom) {
                RECT r = ps.rcPaint;
                if (BitBlt(screen, r.left, r.top, r.right - r.left, r.bottom - r.top,
                           w->paintBuffer.dc, r.left, r.top, SRCCOPY)) {
                    EndPaint(hwnd, &ps);
                    return 0;
                }
            }
            // The Swift callback can run a modal loop or destroy its window.
            // Keep the bitmap in this paint's scope until the callback returns.
            CraPaintBuffer buffer = w->paintBuffer;
            w->paintBuffer = (CraPaintBuffer){0};
            const uint64_t generation = w->paintGeneration;
            w->paintClean = FALSE;
            const BOOL redrawAll = !buffer.dc || buffer.width != bounds.right || buffer.height != bounds.bottom;
            if (redrawAll) preparePaintBuffer(&buffer, screen, bounds.right, bounds.bottom);
            HDC target = buffer.dc ? buffer.dc : screen;
            RECT damage = redrawAll || !buffer.dc ? bounds : ps.rcPaint;
            const int saved = buffer.dc ? SaveDC(target) : 0;
            BOOL bufferValid = saved != 0;
            if (saved) {
                if (IntersectClipRect(target, damage.left, damage.top, damage.right, damage.bottom) == ERROR) {
                    damage = bounds;
                    bufferValid = FALSE;
                }
            } else if (buffer.dc) {
                damage = bounds;
            }
            CraHostEvent e = eventFor(hwnd, CraPaint);
            FillRect(target, &damage, GetSysColorBrush(COLOR_WINDOW));
            e.dc = target;
            e.paintRect = (CraRect){damage.left, damage.top, damage.right - damage.left, damage.bottom - damage.top};
            w->callback(w, &e, w->context);
            if (saved) RestoreDC(target, saved);
            if (buffer.dc && findApplicationWindow(hwnd) == w) {
                captureTextEditBackgrounds(hwnd, buffer.dc, &damage);
                const RECT r = ps.rcPaint;
                BitBlt(screen, r.left, r.top, r.right - r.left, r.bottom - r.top,
                       buffer.dc, r.left, r.top, SRCCOPY);
                if (bufferValid && !w->paintBuffer.dc) {
                    w->paintBuffer = buffer;
                    buffer = (CraPaintBuffer){0};
                    // New invalidations during a reentrant callback must remain dirty.
                    w->paintClean = w->paintGeneration == generation;
                    if (w->paintClean) w->resizeNeedsPaint = FALSE;
                }
            }
            releasePaintBuffer(&buffer);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_MOUSEMOVE:
    case WM_LBUTTONDOWN:
    case WM_LBUTTONDBLCLK:
    case WM_LBUTTONUP: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        watchPointerLeave(w);
        enum CraEvent k = CraPointerMove;
        if (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONDBLCLK) {
            SetCapture(hwnd);
            k = msg == WM_LBUTTONDBLCLK ? CraPointerDouble : CraPointerDown;
        } else if (msg == WM_LBUTTONUP) {
            k = CraPointerUp;
        }
        uint16_t button = 0;
        if (msg == WM_MOUSEMOVE && !(wp & MK_LBUTTON)) {
            if (wp & MK_RBUTTON) button = 1;
            else if (wp & MK_MBUTTON) button = 2;
            else if (wp & MK_XBUTTON1) button = 3;
            else if (wp & MK_XBUTTON2) button = 4;
        }
        setCursorKind(emitAt(w, k, p, 0, 0, button));
        if (msg == WM_LBUTTONUP && GetCapture() == hwnd) ReleaseCapture();
        return 0;
    }
    case WM_RBUTTONDOWN:
    case WM_RBUTTONUP:
    case WM_RBUTTONDBLCLK:
    case WM_MBUTTONDOWN:
    case WM_MBUTTONUP:
    case WM_MBUTTONDBLCLK:
    case WM_XBUTTONDOWN:
    case WM_XBUTTONUP:
    case WM_XBUTTONDBLCLK: {
        const BOOL extra = msg == WM_XBUTTONDOWN || msg == WM_XBUTTONUP || msg == WM_XBUTTONDBLCLK;
        const UINT xButton = extra ? GET_XBUTTON_WPARAM(wp) : 0;
        if (extra && xButton != XBUTTON1 && xButton != XBUTTON2) break;
        const BOOL right = msg == WM_RBUTTONDOWN || msg == WM_RBUTTONUP || msg == WM_RBUTTONDBLCLK;
        const uint16_t button = extra ? (xButton == XBUTTON1 ? 3 : 4) : (right ? 1 : 2);
        const BOOL up = msg == WM_RBUTTONUP || msg == WM_MBUTTONUP || msg == WM_XBUTTONUP;
        const BOOL doubleClick = msg == WM_RBUTTONDBLCLK || msg == WM_MBUTTONDBLCLK || msg == WM_XBUTTONDBLCLK;
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        watchPointerLeave(w);
        setCursorKind(emitAt(w, up ? CraPointerUp : doubleClick ? CraPointerDouble : CraPointerDown,
                             p, 0, 0, button));
        return extra ? TRUE : 0;
    }
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &p);
        double steps = GET_WHEEL_DELTA_WPARAM(wp) / (double)WHEEL_DELTA;
        emitAt(w, CraWheel, p, msg == WM_MOUSEHWHEEL ? steps : 0,
               msg == WM_MOUSEWHEEL ? steps : 0, 0);
        return 0;
    }
    case WM_SETCURSOR:
        if (LOWORD(lp) == HTCLIENT) {
            POINT p;
            GetCursorPos(&p);
            ScreenToClient(hwnd, &p);
            setCursorKind(emitAt(w, CraQueryCursor, p, 0, 0, 0));
            return TRUE;
        }
        break;
    case WM_MOUSELEAVE:
    case WM_CAPTURECHANGED:
    case WM_CANCELMODE: {
        CraHostEvent e = eventFor(hwnd, msg == WM_MOUSELEAVE ? CraPointerLeave : CraPointerCancel);
        addInputMetadata(&e);
        if (msg == WM_MOUSELEAVE) w->tracking = FALSE;
        w->callback(w, &e, w->context);
        break;
    }
    case WM_TIMER:
        if (wp == resizePreviewTimerID) {
            finishResizePreview(w);
            return 0;
        }
        if (wp == timerID) {
            CraHostEvent e = eventFor(hwnd, CraTimer);
            w->callback(w, &e, w->context);
            return 0;
        }
        if (craDisplayLinkDispatch(hwnd, wp)) return 0;
        break;
    case WM_SYSCOMMAND:
        switch (wp & 0xfff0) {
        case SC_CLOSE:
            if (!allowsCaptionAction(w, CraCaptionClose)) return 0;
            break;
        case SC_MINIMIZE:
            if (!allowsCaptionAction(w, CraCaptionMinimize)) return 0;
            break;
        case SC_MAXIMIZE:
            if (!allowsCaptionAction(w, CraCaptionZoom)) return 0;
            break;
        }
        break;
    case WM_CLOSE:
    case closeFromApp: {
        if (w->creating || w->closing || (msg == WM_CLOSE && !allowsCaptionAction(w, CraCaptionClose))) return 0;
        w->closing = TRUE;
        if (msg == WM_CLOSE) {
            CraHostEvent request = eventFor(hwnd, CraCloseRequested);
            if (!w->callback(w, &request, w->context)) {
                w->closing = FALSE;
                return 0;
            }
        }
        CraHostEvent notification = eventFor(hwnd, CraWillClose);
        w->callback(w, &notification, w->context);
        releaseFullscreenFollowers(hwnd);
        DestroyWindow(hwnd);
        return 0;
    }
    case WM_DESTROY: {
        craDisplayLinkStopWindow(hwnd);
        CraHostEvent e = eventFor(hwnd, CraClosed);
        if (!w->creating) {
            CraWindow **link = &windows;
            while (*link && *link != w) link = &(*link)->next;
            if (*link) *link = w->next;
            if (applicationLargeIcon || applicationSmallIcon) setWindowIcons(hwnd, NULL, NULL);
            w->callback(w, &e, w->context);
            if (--windowCount == 0) {
                if (fullscreenKeyboardHook) UnhookWindowsHookEx(fullscreenKeyboardHook);
                fullscreenKeyboardHook = NULL;
                if (lastWindowClosed) lastWindowClosed();
                else PostQuitMessage(0);
            }
        }
        return 0;
    }
    case WM_NCDESTROY:
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        releasePaintBuffer(&w->paintBuffer);
        if (!w->creating) free(w);
        break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

CraWindow *craWindowCreate(const uint16_t *title, CraWindowCallback callback, void *context) {
    if (!callback) return NULL;
    craEnsurePerMonitorDpiAwareness();
    WNDCLASSW wc = {0};
    wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = windowProc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = className;
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return NULL;
    CraWindow *w = calloc(1, sizeof(*w));
    if (!w) return NULL;
    w->creating = TRUE;
    w->callback = callback;
    w->context = context;
    HWND hwnd = CreateWindowExW(0, className, (LPCWSTR)title, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
        GetSystemMetrics(SM_CXSCREEN)/8, GetSystemMetrics(SM_CYSCREEN)/8,
        GetSystemMetrics(SM_CXSCREEN)*3/4, GetSystemMetrics(SM_CYSCREEN)*3/4,
        NULL, NULL, wc.hInstance, w);
    if (!hwnd) { free(w); return NULL; }
    w->creating = FALSE;
    w->next = windows;
    windows = w;
    ++windowCount;
    if (!fullscreenKeyboardHook)
        fullscreenKeyboardHook = SetWindowsHookExW(WH_GETMESSAGE, forwardFullscreenKey, NULL, GetCurrentThreadId());
    if (applicationLargeIcon || applicationSmallIcon)
        setWindowIcons(hwnd, applicationLargeIcon, applicationSmallIcon);
    return w;
}

static BOOL wantsToolWindow(const CraWindow *w) {
    return w->panel || w->accessory ||
        (w->collectionBehavior & (CraCollectionTransient | CraCollectionIgnoresCycle));
}

static void applyWindowChrome(CraWindow *w) {
    if (w->fullscreen || GetPropW(w->hwnd, hostedFullscreenProperty)) return;
    HWND hwnd = w->hwnd;
    const unsigned options = w->captionConfigured ? w->captionStyle : w->panelOptions;
    const DWORD oldStyle = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
    const DWORD oldExtended = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    DWORD style = oldStyle & (WS_VISIBLE | WS_DISABLED | WS_MINIMIZE | WS_MAXIMIZE);
    style |= WS_CLIPCHILDREN;
    if (options & CraPanelResizable) style |= WS_THICKFRAME;
    const unsigned shown = captionCapabilities(w) & ~w->captionHidden;
    const unsigned active = shown & ~w->captionDisabled;
    if (options & CraPanelTitled) {
        style |= WS_CAPTION;
        if (shown) style |= WS_SYSMENU;
        if (active & (1u << CraCaptionMinimize)) style |= WS_MINIMIZEBOX;
        if (active & (1u << CraCaptionZoom)) style |= WS_MAXIMIZEBOX;
    } else {
        style |= WS_POPUP;
    }
    DWORD extended = wantsToolWindow(w) ? oldExtended | WS_EX_TOOLWINDOW : oldExtended & ~WS_EX_TOOLWINDOW;
    if (w->panel) {
        if ((w->panelOptions & CraPanelNonactivating) || !(w->panelOptions & CraPanelCanBecomeKey))
            extended |= WS_EX_NOACTIVATE;
        else
            extended &= ~WS_EX_NOACTIVATE;
    }

    const BOOL clientCaption = (style & WS_CAPTION) == WS_CAPTION &&
        (w->captionAppearance & (CraCaptionHideTitle | CraCaptionTransparent));
    const BOOL captionChanged = clientCaption != w->clientCaption;
    if (style != oldStyle || extended != oldExtended || captionChanged) {
        RECT client = {0};
        POINT origin = {0};
        BOOL preserve = !IsIconic(hwnd) && !IsZoomed(hwnd) &&
                        GetClientRect(hwnd, &client) && ClientToScreen(hwnd, &origin);
        SetWindowLongPtrW(hwnd, GWL_STYLE, style);
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, extended);
        w->clientCaption = clientCaption;
        w->compositionNeedsRefresh = TRUE;
        UINT flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED;
        if (preserve)
            preserve = adjustContentInsets(w, &client, style, extended, GetDpiForWindow(hwnd));
        if (!preserve) flags |= SWP_NOMOVE | SWP_NOSIZE;
        SetWindowPos(hwnd, NULL, origin.x + client.left, origin.y + client.top,
                     client.right - client.left, client.bottom - client.top, flags);
    }
    if (findApplicationWindow(hwnd) != w) return;
    if (w->compositionNeedsRefresh) setClientComposition(w, w->desktopBackdrop, w->transparentClient);
    HMENU systemMenu = GetSystemMenu(hwnd, FALSE);
    if (systemMenu) {
        const BOOL closeAllowed = (active & (1u << CraCaptionClose)) != 0;
        const UINT previous = EnableMenuItem(systemMenu, SC_CLOSE, MF_BYCOMMAND | (closeAllowed ? MF_ENABLED : MF_GRAYED));
        if (previous != (UINT)-1 && (!!(previous & (MF_DISABLED | MF_GRAYED)) == closeAllowed)) DrawMenuBar(hwnd);
    }
}

static void updateFullscreenTaskbar(HWND hwnd, BOOL fullscreen) {
    ITaskbarList2 *taskbar = NULL;
    if (SUCCEEDED(CoCreateInstance(&CLSID_TaskbarList, NULL, CLSCTX_INPROC_SERVER,
                                   &IID_ITaskbarList2, (void **)&taskbar))) {
        if (SUCCEEDED(taskbar->lpVtbl->HrInit(taskbar))) taskbar->lpVtbl->MarkFullscreenWindow(taskbar, hwnd, fullscreen);
        taskbar->lpVtbl->Release(taskbar);
    }
}

int craWindowHasHostedFullscreen(void *window) {
    return findApplicationWindow((HWND)window) && GetPropW((HWND)window, hostedFullscreenProperty);
}

int craWindowCanFullscreen(void *window) {
    HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w || w->closing || w->attachedParent || !IsWindowVisible(hwnd) || !IsWindowEnabled(hwnd) || IsIconic(hwnd))
        return 0;
    if (w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty)) return 1;
    return !isFullscreenAuxiliary(w) && (!w->panel || (w->collectionBehavior & CraCollectionFullscreenPrimary));
}

void craWindowRefreshFullscreenTaskbar(void *window) {
    HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (w && !GetPropW(hwnd, hostedFullscreenProperty)) {
        if (!w->fullscreen) releaseFullscreenFollowers(hwnd);
        updateFullscreenTaskbar(hwnd, w->fullscreen);
    }
}

static BOOL setFullscreenStyle(HWND hwnd, int index, LONG_PTR style) {
    SetLastError(0);
    return SetWindowLongPtrW(hwnd, index, style) != 0 || GetLastError() == 0;
}

static BOOL restoreWindowedPlacement(HWND hwnd, CraWindow *w, const WINDOWPLACEMENT *placement,
                                     LONG_PTR style, LONG_PTR extended) {
    if (findApplicationWindow(hwnd) != w) return FALSE;
    // Restore the normal rectangle using WINDOWPLACEMENT's workspace
    // coordinates. Win32 reinstates WS_MAXIMIZE from the saved show command.
    w->fullscreen = FALSE;
    const BOOL styled = setFullscreenStyle(hwnd, GWL_STYLE, style & ~WS_MAXIMIZE) &&
                        setFullscreenStyle(hwnd, GWL_EXSTYLE, extended);
    const BOOL positioned = findApplicationWindow(hwnd) == w && SetWindowPlacement(hwnd, placement);
    const BOOL framed = findApplicationWindow(hwnd) == w &&
        SetWindowPos(hwnd, NULL, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    return styled && positioned && framed && findApplicationWindow(hwnd) == w;
}

int craWindowSetFullscreen(void *window, int fullscreen) {
    HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w || !craWindowCanFullscreen(hwnd) || GetPropW(hwnd, hostedFullscreenProperty)) return 0;
    const BOOL entering = fullscreen != 0;
    if (w->fullscreen == entering) return 1;

    if (entering) {
        WINDOWPLACEMENT placement = {.length = sizeof(placement)};
        MONITORINFO monitor = {.cbSize = sizeof(monitor)};
        if (!GetWindowPlacement(hwnd, &placement) ||
            !GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) return 0;
        const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
        const LONG_PTR extended = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        w->windowedPlacement = placement;
        w->windowedStyle = style;
        w->windowedExtendedStyle = extended;
        w->fullscreen = TRUE;
        w->compositionNeedsRefresh = TRUE;
        if (IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
        if (findApplicationWindow(hwnd) != w) return 0;
        const LONG_PTR fullscreenStyle = (style | WS_POPUP) &
            ~(LONG_PTR)(WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_MAXIMIZE);
        const LONG_PTR fullscreenExtended = extended &
            ~(LONG_PTR)(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);
        const RECT frame = monitor.rcMonitor;
        if (!setFullscreenStyle(hwnd, GWL_STYLE, fullscreenStyle) ||
            !setFullscreenStyle(hwnd, GWL_EXSTYLE, fullscreenExtended) ||
            !SetWindowPos(hwnd, NULL, frame.left, frame.top, frame.right - frame.left, frame.bottom - frame.top,
                          SWP_NOACTIVATE | SWP_NOZORDER | SWP_FRAMECHANGED)) {
            restoreWindowedPlacement(hwnd, w, &placement, style, extended);
            return 0;
        }
        if (findApplicationWindow(hwnd) != w) return 0;
    } else {
        const WINDOWPLACEMENT placement = w->windowedPlacement;
        const LONG_PTR style = w->windowedStyle;
        const LONG_PTR fullscreenStyle = GetWindowLongPtrW(hwnd, GWL_STYLE);
        const LONG_PTR fullscreenExtended = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        const LONG_PTR extended = (w->windowedExtendedStyle & ~(LONG_PTR)WS_EX_TOPMOST) |
                                  (fullscreenExtended & WS_EX_TOPMOST);
        RECT frame;
        if (!GetWindowRect(hwnd, &frame)) return 0;
        if (!restoreWindowedPlacement(hwnd, w, &placement, style, extended)) {
            if (findApplicationWindow(hwnd) == w) {
                w->fullscreen = TRUE;
                setFullscreenStyle(hwnd, GWL_STYLE, fullscreenStyle);
                setFullscreenStyle(hwnd, GWL_EXSTYLE, fullscreenExtended);
                SetWindowPos(hwnd, NULL, frame.left, frame.top, frame.right - frame.left, frame.bottom - frame.top,
                             SWP_NOACTIVATE | SWP_NOZORDER | SWP_FRAMECHANGED);
            }
            return 0;
        }
        w->compositionNeedsRefresh = TRUE;
        applyWindowChrome(w);
        if (findApplicationWindow(hwnd) != w) return 0;
    }
    if (!entering) releaseFullscreenFollowers(hwnd);
    updateFullscreenTaskbar(hwnd, entering);
    return 1;
}

void craWindowConfigurePanel(CraWindow *w, unsigned options) {
    if (!w || w->closing || (w->panel && w->panelOptions == options)) return;
    w->panel = TRUE;
    w->panelOptions = options;
    applyWindowChrome(w);
}

void craWindowConfigureCaption(CraWindow *w, unsigned style, unsigned hidden, unsigned disabled) {
    if (!w || w->closing) return;
    if (w->captionConfigured && w->captionStyle == style &&
        w->captionHidden == hidden && w->captionDisabled == disabled) return;
    w->captionConfigured = TRUE;
    w->captionStyle = style;
    w->captionHidden = hidden;
    w->captionDisabled = disabled;
    applyWindowChrome(w);
}

void craWindowSetCaptionAppearance(CraWindow *w, unsigned appearance) {
    if (!w || w->closing || w->captionAppearance == appearance) return;
    w->captionAppearance = appearance;
    const HWND hwnd = w->hwnd;
    applyWindowChrome(w);
    if (findApplicationWindow(hwnd) == w) invalidateHostRect(hwnd, NULL, FALSE);
}

void craWindowSetBackgroundDraggable(CraWindow *w, int enabled) {
    if (w && !w->closing) w->backgroundDraggable = enabled != 0;
}

int craWindowCaptionHeight(void *handle, unsigned dpi) {
    HWND hwnd = (HWND)handle;
    CraWindow *w = findApplicationWindow(hwnd);
    return w && hasClientCaption(w) ? captionHeight(hwnd, dpi) : 0;
}

int craWindowAdjustContentInsets(void *handle, unsigned dpi, CraRect *insets) {
    HWND hwnd = (HWND)handle;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w || !insets) return 0;
    const DWORD style = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
    const DWORD extended = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    RECT rect = {0};
    if (!adjustContentInsets(w, &rect, style, extended, dpi)) return 0;
    *insets = (CraRect){rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top};
    return 1;
}

void craWindowPaintClientCaption(CraWindow *w, void *rawDC, int dark) {
    if (!w || !rawDC || !hasClientCaption(w)) return;
    const BOOL hide = (w->captionAppearance & CraCaptionHideTitle) != 0;
    const BOOL transparent = (w->captionAppearance & CraCaptionTransparent) != 0;
    if (hide && transparent) return;

    HWND hwnd = w->hwnd;
    HDC dc = (HDC)rawDC;
    RECT band;
    if (!GetClientRect(hwnd, &band)) return;
    const UINT dpi = GetDpiForWindow(hwnd);
    band.bottom = min(band.bottom, captionHeight(hwnd, dpi));

    const BOOL active = GetForegroundWindow() == hwnd;
    if (!transparent) FillRect(dc, &band, GetSysColorBrush(active ? COLOR_ACTIVECAPTION : COLOR_INACTIVECAPTION));
    if (hide) return;

    // Leave DWM's genuine caption controls exposed on the trailing edge.
    RECT buttons, outer;
    POINT client = {0};
    if ((GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_SYSMENU) &&
        SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CAPTION_BUTTON_BOUNDS, &buttons, sizeof(buttons))) &&
        GetWindowRect(hwnd, &outer) && ClientToScreen(hwnd, &client))
        band.right = min(band.right, outer.left + buttons.left - client.x);
    band.left += MulDiv(12, dpi, USER_DEFAULT_SCREEN_DPI);
    if (band.right <= band.left) return;

    wchar_t title[512];
    const int length = GetWindowTextW(hwnd, title, ARRAYSIZE(title));
    if (!length) return;
    NONCLIENTMETRICSW metrics = {.cbSize = sizeof(metrics)};
    const BOOL toolWindow = (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) != 0;
    HFONT font = SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0, dpi) ?
        CreateFontIndirectW(toolWindow ? &metrics.lfSmCaptionFont : &metrics.lfCaptionFont) : NULL;
    const int state = SaveDC(dc);
    if (state) {
        if (font) SelectObject(dc, font);
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, transparent ? (dark && !craSystemHighContrast() ? RGB(245, 245, 245) : GetSysColor(COLOR_WINDOWTEXT)) :
                     GetSysColor(active ? COLOR_CAPTIONTEXT : COLOR_INACTIVECAPTIONTEXT));
        DrawTextW(dc, title, length, &band, DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX);
        RestoreDC(dc, state);
    }
    if (font) DeleteObject(font);
}

int craWindowCaptionControl(void *window, unsigned control, CraCaptionControlInfo *information) {
    if (!information || control > CraCaptionZoom) return 0;
    HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w) return 0;
    const unsigned indices[] = {5, 2, 3};
    const unsigned index = indices[control];
    TITLEBARINFOEX title = {.cbSize = sizeof(title)};
    SendMessageW(hwnd, WM_GETTITLEBARINFOEX, 0, (LPARAM)&title);
    if (findApplicationWindow(hwnd) != w) return 0;
    const DWORD style = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
    const RECT controlRect = title.rgrect[index];
    const DWORD state = title.rgstate[index];
    information->frame = (CraRect){0};
    information->visible = (style & WS_CAPTION) == WS_CAPTION && (style & WS_SYSMENU) &&
        !IsRectEmpty(&controlRect) && !(state & (STATE_SYSTEM_INVISIBLE | STATE_SYSTEM_OFFSCREEN));
    information->enabled = allowsCaptionAction(w, control) &&
        (!information->visible || !(state & STATE_SYSTEM_UNAVAILABLE));
    if (information->visible) {
        RECT client;
        POINT bottomLeft = {controlRect.left, controlRect.bottom};
        const double scale = GetDpiForWindow(hwnd) / 96.0;
        if (scale > 0 && GetClientRect(hwnd, &client) && ScreenToClient(hwnd, &bottomLeft)) {
            information->frame = (CraRect){
                bottomLeft.x / scale, (client.bottom - bottomLeft.y) / scale,
                (controlRect.right - controlRect.left) / scale,
                (controlRect.bottom - controlRect.top) / scale
            };
        }
    }
    return 1;
}

void craWindowPerformCaptionAction(void *window, unsigned control) {
    if (control > CraCaptionZoom) return;
    HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w || !allowsCaptionAction(w, control) || !IsWindowEnabled(hwnd)) return;
    switch (control) {
    case CraCaptionClose: SendMessageW(hwnd, WM_CLOSE, 0, 0); break;
    case CraCaptionMinimize: ShowWindow(hwnd, SW_MINIMIZE); break;
    case CraCaptionZoom: ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE); break;
    }
}

void craWindowSetActivationSuppressed(CraWindow *w, int suppressed) {
    if (!w || w->closing || w->activationSuppressed == !!suppressed) return;
    w->activationSuppressed = !!suppressed;
    if (w->attachedParent)
        orderAttachedWindows(findApplicationWindow(w->attachedParent), 0, 0);
    else if (suppressed)
        ShowWindow(w->hwnd, SW_HIDE);
    else if (w->requestedVisible)
        craWindowOrderFront(w, 0);
}

static BOOL prepareCollectionPresentation(CraWindow *window) {
    if (window->attachedParent) return TRUE;
    const HWND hwnd = window->hwnd;
    if ((window->collectionBehavior & CraCollectionMoveToActiveDesktop) && !moveWindowToActiveDesktop(window))
        return FALSE;
    CraWindow *live = findApplicationWindow(hwnd);
    if (live != window || live->closing) return FALSE;
    attachToForegroundFullscreenWindow(live);
    return findApplicationWindow(hwnd) == live;
}

void craWindowShow(CraWindow *w, int maximized) {
    if (w->applicationHidden) { w->requestedVisible = TRUE; return; }
    if (w->panel || w->activationSuppressed) {
        craWindowOrderFront(w, 1);
        return;
    }
    const HWND hwnd = w->hwnd;
    const BOOL activate = prepareCollectionPresentation(w);
    if (findApplicationWindow(hwnd) != w || w->closing) return;
    w->requestedVisible = TRUE;
    ShowWindow(hwnd, activate ? (maximized ? SW_MAXIMIZE : SW_SHOWNORMAL) : SW_SHOWNOACTIVATE);
    if (activate) SetForegroundWindow(hwnd);
    UpdateWindow(hwnd);
}
void craWindowOrderFront(CraWindow *w, int activate) {
    const HWND orderWindow = w->hwnd;
    const BOOL wasSuppressed = w->activationSuppressed;
    w->requestedVisible = TRUE;
    if (w->applicationHidden) return;
    if (!panelMayActivate(w) || w->attachedOrder < 0) activate = 0;
    if (wasSuppressed && !activate) return;
    if (!prepareCollectionPresentation(w)) activate = 0;
    w = findApplicationWindow(orderWindow);
    if (!w || w->closing) return;
    if (activate) w->activationSuppressed = FALSE;
    if (w->attachedParent) {
        const HWND hwnd = w->hwnd;
        const int order = w->attachedOrder;
        orderAttachedWindows(findApplicationWindow(w->attachedParent), 0, 0);
        if (activate && order > 0) craActivateApplicationWindow(hwnd);
        if (wasSuppressed && !craForegroundApplicationWindow())
            craWindowSetActivationSuppressed(findApplicationWindow(hwnd), TRUE);
        return;
    }
    if (activate) {
        ShowWindow(w->hwnd, IsIconic(w->hwnd) ? SW_RESTORE : SW_SHOW);
        SetForegroundWindow(w->hwnd);
    } else {
        SetWindowPos(w->hwnd, HWND_TOP, 0, 0, 0, 0,
                     SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    }
    w = findApplicationWindow(orderWindow);
    if (!w) return;
    if (wasSuppressed && !craForegroundApplicationWindow()) {
        craWindowSetActivationSuppressed(w, TRUE);
        return;
    }
    CraHostEvent e = eventFor(w->hwnd, CraActive);
    w->callback(w, &e, w->context);
    UpdateWindow(orderWindow);
}

void craWindowOrderBack(CraWindow *w) {
    if (!w || w->closing) return;
    w->requestedVisible = TRUE;
    if (w->activationSuppressed || w->applicationHidden) return;
    if (w->attachedParent) {
        orderAttachedWindows(findApplicationWindow(w->attachedParent), 0, 0);
        return;
    }
    HWND after = HWND_BOTTOM;
    UINT flags = SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER | SWP_SHOWWINDOW;
    if (isTopmost(w->hwnd)) {
        // HWND_BOTTOM demotes a topmost HWND. Follow the actual Z-order to
        // the last topmost HWND below this one, if it isn't there already.
        after = NULL;
        for (HWND other = GetWindow(w->hwnd, GW_HWNDNEXT); other; other = GetWindow(other, GW_HWNDNEXT))
            if (isTopmost(other)) after = other;
        if (!after) flags |= SWP_NOZORDER;
    }
    SetWindowPos(w->hwnd, after, 0, 0, 0, 0, flags);
}

void craWindowSetLayeredInput(CraWindow *w, uint8_t alpha, int ignoresMouse) {
    if (!w || w->closing) return;
    const HWND hwnd = w->hwnd;
    const BOOL usedToCover = occlusionInvalidation && windowCoversPixels(hwnd, w);
    const LONG_PTR oldStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    // A layered WS_EX_TRANSPARENT window passes clicks through even across threads.
    const LONG_PTR required = ignoresMouse ? WS_EX_LAYERED | WS_EX_TRANSPARENT :
                              alpha < 255 ? WS_EX_LAYERED : 0;
    const LONG_PTR baseStyle = oldStyle & ~w->managedLayerStyles;
    const LONG_PTR style = baseStyle | required;
    if (style != oldStyle) {
        SetLastError(0);
        if (!SetWindowLongPtrW(hwnd, GWL_EXSTYLE, style) && GetLastError()) return;
    }
    w->managedLayerStyles = required & ~baseStyle;
    if (style & WS_EX_LAYERED) {
        SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
    } else if (oldStyle & WS_EX_LAYERED) {
        markPaintDirty(hwnd);
        RedrawWindow(hwnd, NULL, NULL, RDW_INVALIDATE | RDW_FRAME | RDW_ALLCHILDREN);
    }
    if (occlusionInvalidation && usedToCover != windowCoversPixels(hwnd, w)) occlusionInvalidation();
}

void craWindowFocus(CraWindow *window) {
    if (window && GetActiveWindow() == window->hwnd && GetFocus() != window->hwnd) {
        SetFocus(window->hwnd);
    }
}

void craWindowHide(CraWindow *w) {
    w->requestedVisible = FALSE;
    ShowWindow(w->hwnd, SW_HIDE);
    CraHostEvent e = eventFor(w->hwnd, CraActive);
    w->callback(w, &e, w->context);
}

// Hiding an application preserves the requested visibility and HWND placement.
void craWindowSetApplicationHidden(CraWindow *w, int hidden) {
    if (!w || w->closing || w->applicationHidden == !!hidden) return;
    w->applicationHidden = !!hidden;
    if (hidden) {
        ShowWindow(w->hwnd, SW_HIDE);
    } else if (w->attachedParent) {
        orderAttachedWindows(findApplicationWindow(w->attachedParent), 0, 0);
    } else if (w->requestedVisible && !w->activationSuppressed) {
        SetWindowPos(w->hwnd, NULL, 0, 0, 0, 0,
                     SWP_SHOWWINDOW | SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER);
    }
}

static BOOL updateToolWindowEligibility(CraWindow *w) {
    const HWND hwnd = w->hwnd;
    const BOOL tool = wantsToolWindow(w);
    const BOOL wasTool = (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) != 0;
    if (wasTool == tool) return TRUE;
    // Explorer updates its taskbar entry when the window becomes visible.
    const BOOL visible = IsWindowVisible(hwnd);
    const BOOL active = GetForegroundWindow() == hwnd;
    if (visible) ShowWindow(hwnd, SW_HIDE);
    if (findApplicationWindow(hwnd) != w) return 0;
    if (w->fullscreen || GetPropW(hwnd, hostedFullscreenProperty)) {
        const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        setFullscreenStyle(hwnd, GWL_EXSTYLE, tool ? style | WS_EX_TOOLWINDOW : style & ~WS_EX_TOOLWINDOW);
    } else {
        applyWindowChrome(w);
    }
    if (findApplicationWindow(hwnd) != w) return FALSE;
    const BOOL ok = ((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) != 0) == tool;
    UINT flags = SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE;
    if (visible && !w->applicationHidden && w->requestedVisible && !w->activationSuppressed)
        flags |= SWP_SHOWWINDOW;
    SetWindowPos(hwnd, NULL, 0, 0, 0, 0, flags);
    if (active && (flags & SWP_SHOWWINDOW)) craActivateApplicationWindow(hwnd);
    return ok;
}

int craWindowSetAccessory(CraWindow *w, int accessory) {
    if (!w || w->closing) return 0;
    if (w->accessory == !!accessory) return 1;
    const HWND hwnd = w->hwnd;
    w->accessory = !!accessory;
    if (updateToolWindowEligibility(w)) return 1;
    if (findApplicationWindow(hwnd) == w) w->accessory = !accessory;
    return 0;
}

void craWindowSetCollectionBehavior(CraWindow *w, unsigned behavior) {
    if (!w || w->closing) return;
    const HWND hwnd = w->hwnd;
    w->collectionBehavior = behavior;
    if (!isFullscreenAuxiliary(w)) setFullscreenOwner(w, NULL);
    if (findApplicationWindow(hwnd) == w) updateToolWindowEligibility(w);
}

void craWindowSetTitle(CraWindow *w, const uint16_t *title) {
    const HWND hwnd = w->hwnd;
    const BOOL redraw = hasClientCaption(w);
    SetWindowTextW(hwnd, (LPCWSTR)title);
    if (redraw && findApplicationWindow(hwnd) == w) invalidateHostRect(hwnd, NULL, FALSE);
}

void craWindowSetContentFrame(CraWindow *w, CraRect frame) {
    if (w && (w->fullscreen || GetPropW(w->hwnd, hostedFullscreenProperty))) return;
    const DWORD dpi = GetDpiForWindow(w->hwnd);
    const double scale = dpi / 96.0;
    const double width = round(frame.width * scale), height = round(frame.height * scale);
    if (!(width > 0 && height > 0)) return;

    RECT insets = {0};
    const DWORD style = (DWORD)GetWindowLongPtrW(w->hwnd, GWL_STYLE);
    const DWORD exStyle = (DWORD)GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    if (!adjustContentInsets(w, &insets, style, exStyle, dpi)) return;

    const double x = round(frame.x * scale) + insets.left;
    const double y = round(GetSystemMetrics(SM_CYSCREEN) - (frame.y + frame.height) * scale) + insets.top;
    const double outerWidth = width + insets.right - insets.left;
    const double outerHeight = height + insets.bottom - insets.top;
    if (!(x >= INT_MIN && x <= INT_MAX && y >= INT_MIN && y <= INT_MAX) ||
        !(outerWidth <= INT_MAX && outerHeight <= INT_MAX)) return;
    SetWindowPos(w->hwnd, NULL, (int)x, (int)y, (int)outerWidth, (int)outerHeight,
                 SWP_NOACTIVATE | SWP_NOZORDER);
}

int craWindowResizeHit(void *handle, double x, double y) {
    HWND hwnd = (HWND)handle;
    RECT client;
    if (!findApplicationWindow(hwnd) || !GetClientRect(hwnd, &client)) return -1;
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    const double px = round(x * scale), py = client.bottom - round(y * scale);
    if (!(scale > 0 && px >= LONG_MIN && px <= LONG_MAX && py >= LONG_MIN && py <= LONG_MAX)) return -1;
    POINT screen = {(LONG)px, (LONG)py};
    if (!ClientToScreen(hwnd, &screen) || screen.x < SHRT_MIN || screen.x > SHRT_MAX ||
        screen.y < SHRT_MIN || screen.y > SHRT_MAX) return -1;
    const LRESULT hit = SendMessageW(hwnd, WM_NCHITTEST, 0, MAKELPARAM(screen.x, screen.y));
    if (hit == HTERROR || hit == HTNOWHERE) return -1;
    return hit >= HTLEFT && hit <= HTBOTTOMRIGHT;
}

int craSystemShowsArrowCursor(void) {
    void *cursor = craCurrentSystemCursor(NULL, NULL);
    return cursor ? cursor == craBuiltinCursor(CraArrow) : -1;
}

void *craWindowHandle(CraWindow *w) { return w->hwnd; }
void craBeginWindowDrag(void *window) {
    const HWND hwnd = (HWND)window;
    CraWindow *w = findApplicationWindow(hwnd);
    if (!w || w->closing || w->inLiveMove || w->dragQueued) return;
    // Releasing capture dispatches a cancel synchronously. Let AppKit finish
    // the current mouse handler before handing off to Windows' move loop.
    w->dragQueued = PostMessageW(hwnd, dragFromApp, (WPARAM)GetCapture(), 0) != 0;
}
void craWindowClose(CraWindow *w) { PostMessageW(w->hwnd, closeFromApp, 0, 0); }
void craWindowCloseSynchronously(CraWindow *w) { SendMessageW(w->hwnd, closeFromApp, 0, 0); }
void craWindowInvalidate(CraWindow *w) { invalidateHostRect(w->hwnd, NULL, FALSE); }

void craWindowInvalidateRect(CraWindow *w, CraRect pixels) {
    RECT bounds;
    if (!GetClientRect(w->hwnd, &bounds)) return;
    const RECT rect = {
        (LONG)fmax(0, fmin(bounds.right, floor(pixels.x))),
        (LONG)fmax(0, fmin(bounds.bottom, floor(pixels.y))),
        (LONG)fmax(0, fmin(bounds.right, ceil(pixels.x + pixels.width))),
        (LONG)fmax(0, fmin(bounds.bottom, ceil(pixels.y + pixels.height)))
    };
    if (!IsRectEmpty(&rect)) invalidateHostRect(w->hwnd, &rect, FALSE);
}
void craWindowSetTimer(CraWindow *w, unsigned ms) { SetTimer(w->hwnd, timerID, ms, NULL); }
void craWindowStopTimer(CraWindow *w) { KillTimer(w->hwnd, timerID); }

// These two libdispatch entry points are also used by Swift CoreFoundation on
// Windows to wait for main-queue work alongside Win32 messages.
__declspec(dllimport) HANDLE _dispatch_get_main_queue_handle_4CF(void);
__declspec(dllimport) void _dispatch_main_queue_callback_4CF(void *);

void craSetLastWindowClosedCallback(CraLastWindowClosedCallback callback) { lastWindowClosed = callback; }
void craQuitEventLoop(void) { PostQuitMessage(0); }

static int runEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait,
                        CraRunLoopContinue shouldContinue) {
    HANDLE mainQueue = _dispatch_get_main_queue_handle_4CF();
    if (!mainQueue || mainQueue == INVALID_HANDLE_VALUE || !foundationDeadline) return -1;
    while (!shouldContinue || shouldContinue()) {
        DWORD timeout = foundationDeadline();
        if (shouldContinue && !shouldContinue()) break;
        DWORD ready = MsgWaitForMultipleObjectsEx(1, &mainQueue, 0, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        // A poll that finds work immediately is still the same active pass.
        if (ready == WAIT_TIMEOUT && timeout > 0) {
            if (observeWait) observeWait(0);
            ready = MsgWaitForMultipleObjectsEx(1, &mainQueue, timeout, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            if (ready != WAIT_FAILED && observeWait) observeWait(1);
        }
        if (ready == WAIT_FAILED) return -1;
        if (ready == WAIT_OBJECT_0) _dispatch_main_queue_callback_4CF(NULL);
        // Bound the batch so heavy native input cannot starve Foundation timers.
        MSG message;
        for (unsigned i = 0; i < 32 && (!shouldContinue || shouldContinue()) &&
                                 PeekMessageW(&message, NULL, 0, 0, PM_REMOVE); ++i) {
            if (message.message == WM_QUIT) {
                if (shouldContinue) PostQuitMessage((int)message.wParam);
                return shouldContinue ? -1 : (int)message.wParam;
            }
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    return 0;
}

int craRunEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait) {
    return runEventLoop(foundationDeadline, observeWait, NULL);
}

int craRunModalEventLoop(CraRunLoopDeadline foundationDeadline, CraRunLoopWaitObserver observeWait,
                         CraRunLoopContinue shouldContinue) {
    return shouldContinue ? runEventLoop(foundationDeadline, observeWait, shouldContinue) : -1;
}

struct CraTextEdit {
    HWND parent, hwnd;
    HFONT font, cueFont;
    HBRUSH background, inheritedBackground;
    int fontPixels, fontWeight, monospaced, textRGB, cueRGB, backgroundRGB;
    BOOL drawsBackground, multiline, focusRing;
    wchar_t *attributedCue;
    CraTextEditCallback callback;
    void *context;
    unsigned notifying;
    unsigned ignoreChar, typingChar;
    BOOL composing, changing, closed;
    BOOL customSelection;
    uint32_t selectionFill, selectionInk;
    uint8_t fillAlpha, inkAlpha;
    int caretRGB;
    HBITMAP caretBitmap;
    HDC selectionMaskDC;
    COLORREF selectionMaskKey;
};

static const UINT_PTR textEditSubclass = 1;
static LRESULT CALLBACK textEditProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data);

static void disposeTextEdit(CraTextEdit *edit) {
    if (edit->caretBitmap) DeleteObject(edit->caretBitmap);
    if (edit->background) DeleteObject(edit->background);
    if (edit->inheritedBackground) DeleteObject(edit->inheritedBackground);
    if (edit->font) DeleteObject(edit->font);
    if (edit->cueFont) DeleteObject(edit->cueFont);
    free(edit->attributedCue);
    free(edit);
}

static int notifyTextEdit(CraTextEdit *edit, enum CraTextEditEvent kind, unsigned key,
                          unsigned modifiers, const uint16_t *text) {
    if (edit->closed) return 0;
    edit->notifying++;
    int handled = edit->callback(edit->context, kind, key, modifiers, text);
    edit->notifying--;
    if (edit->closed && !edit->notifying) disposeTextEdit(edit);
    return handled;
}

static void reportTextChange(CraTextEdit *edit) {
    if (edit->changing || edit->composing || edit->closed || !edit->hwnd) return;
    int length = GetWindowTextLengthW(edit->hwnd);
    if (length < 0 || length == INT_MAX) return;
    uint16_t *text = calloc((size_t)length + 1, sizeof(*text));
    if (!text) return;
    GetWindowTextW(edit->hwnd, (wchar_t *)text, length + 1);
    CraHostEvent event = eventFor(edit->parent, CraKeyDown);
    addInputMetadata(&event);
    notifyTextEdit(edit, CraTextChanged, edit->typingChar, event.keyModifiers, text);
    free(text);
}

static COLORREF textEditColor(int rgb) { return RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255); }

// The parent paints its layers into a full client bitmap before clipping
// out native children. Copy just the pixels behind each borderless editor.
static void captureTextEditBackgrounds(HWND parent, HDC canvas, const RECT *painted) {
    RECT bounds;
    if (!GetClientRect(parent, &bounds)) return;
    for (HWND child = GetWindow(parent, GW_CHILD); child; child = GetWindow(child, GW_HWNDNEXT)) {
        DWORD_PTR context;
        if (!GetWindowSubclass(child, textEditProc, textEditSubclass, &context)) continue;
        CraTextEdit *edit = (CraTextEdit *)context;
        if (edit->drawsBackground || !IsWindowVisible(child)) continue;
        RECT client, intersection;
        if (!GetClientRect(child, &client) || IsRectEmpty(&client)) continue;
        const int width = client.right, height = client.bottom;
        MapWindowPoints(child, parent, (POINT *)&client, 2);
        if (edit->inheritedBackground && !IntersectRect(&intersection, &client, painted)) continue;
        HDC behind = CreateCompatibleDC(canvas);
        HBITMAP bitmap = behind ? CreateCompatibleBitmap(canvas, width, height) : NULL;
        HBRUSH brush = NULL;
        if (bitmap) {
            HGDIOBJ previous = SelectObject(behind, bitmap);
            if (previous && previous != HGDI_ERROR) {
                const RECT bitmapBounds = {0, 0, width, height};
                FillRect(behind, &bitmapBounds, GetSysColorBrush(COLOR_WINDOW));
                if (IntersectRect(&intersection, &client, &bounds) &&
                    BitBlt(behind, intersection.left - client.left, intersection.top - client.top,
                           intersection.right - intersection.left, intersection.bottom - intersection.top,
                           canvas, intersection.left, intersection.top, SRCCOPY)) {
                    brush = CreatePatternBrush(bitmap);
                }
                SelectObject(behind, previous);
            }
            DeleteObject(bitmap);
        }
        if (behind) DeleteDC(behind);
        if (brush) {
            if (edit->inheritedBackground) DeleteObject(edit->inheritedBackground);
            edit->inheritedBackground = brush;
            InvalidateRect(child, NULL, TRUE);
        }
    }
}

static HBRUSH textEditBackground(CraTextEdit *edit, HDC dc) {
    if (craSystemHighContrast()) {
        SetBkMode(dc, OPAQUE);
        SetBkColor(dc, GetSysColor(COLOR_WINDOW));
        return GetSysColorBrush(COLOR_WINDOW);
    }
    if (!edit->drawsBackground && edit->inheritedBackground) {
        SetBrushOrgEx(dc, 0, 0, NULL);
        SetBkMode(dc, TRANSPARENT);
        return edit->inheritedBackground;
    }
    SetBkColor(dc, edit->drawsBackground && edit->background ? textEditColor(edit->backgroundRGB)
                                                           : GetSysColor(COLOR_WINDOW));
    SetBkMode(dc, OPAQUE);
    return edit->drawsBackground && edit->background ? edit->background : GetSysColorBrush(COLOR_WINDOW);
}

#include "TextEditSelection.h"

static void paintEditFocus(CraTextEdit *edit, HDC dc) {
    RECT bounds;
    if (dc && edit->focusRing && GetFocus() == edit->hwnd && GetClientRect(edit->hwnd, &bounds)) {
        // Retain the native caret and selection. The ring only marks the edge
        // of the edit's client area, independently of WS_BORDER.
        FrameRect(dc, &bounds, GetSysColorBrush(COLOR_HIGHLIGHT));
    }
}

static HFONT makeEditFont(int pixels, int weight, int monospaced) {
    return CreateFontW(-pixels, 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                       OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH,
                       monospaced ? L"Consolas" : L"Segoe UI");
}

static void paintAttributedCue(CraTextEdit *edit, HDC dc) {
    if (!dc || !edit->hwnd || !edit->attributedCue || GetWindowTextLengthW(edit->hwnd)) return;
    RECT bounds;
    if (!GetClientRect(edit->hwnd, &bounds)) return;
    const int state = SaveDC(dc);
    if (!state) return;
    FillRect(dc, &bounds, textEditBackground(edit, dc));
    if (edit->cueFont) SelectObject(dc, edit->cueFont);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, craSystemHighContrast() ? GetSysColor(COLOR_GRAYTEXT) : textEditColor(edit->cueRGB));
    DrawTextW(dc, edit->attributedCue, -1, &bounds,
              (edit->multiline ? DT_WORDBREAK : DT_SINGLELINE) | DT_LEFT | DT_NOPREFIX | DT_END_ELLIPSIS);
    paintEditFocus(edit, dc);
    RestoreDC(dc, state);
}

static LRESULT CALLBACK textParentProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data) {
    CraTextEdit *edit = (CraTextEdit *)data;
    if ((message == WM_CTLCOLOREDIT || message == WM_CTLCOLORSTATIC) &&
        lp && (HWND)lp == edit->hwnd) {
        HDC dc = (HDC)wp;
        if (dc == edit->selectionMaskDC) {
            SetTextColor(dc, edit->selectionMaskKey);
            SetBkColor(dc, edit->selectionMaskKey);
            SetDCBrushColor(dc, edit->selectionMaskKey);
            return (LRESULT)GetStockObject(DC_BRUSH);
        }
        SetTextColor(dc, edit->textRGB < 0 || craSystemHighContrast() ? GetSysColor(COLOR_WINDOWTEXT)
                                                                    : textEditColor(edit->textRGB));
        return (LRESULT)textEditBackground(edit, dc);
    }
    if (message == WM_COMMAND && lp && (HWND)lp == edit->hwnd && HIWORD(wp) == EN_CHANGE) {
        reportTextChange(edit);
    } else if (message == WM_NCDESTROY) {
        edit->parent = NULL;
        RemoveWindowSubclass(hwnd, textParentProc, id);
    }
    return DefSubclassProc(hwnd, message, wp, lp);
}

static LRESULT CALLBACK textEditProc(HWND hwnd, UINT message, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR data) {
    CraTextEdit *edit = (CraTextEdit *)data;
    // EDIT may draw directly into its DC during input. Schedule the themed repaint
    // after the native editor has updated selection, scrolling and IME state.
    if (edit->customSelection && (message == EM_SETSEL || message == WM_CHAR ||
        message == WM_KEYDOWN || message == WM_LBUTTONDOWN || message == WM_LBUTTONUP ||
        message == WM_LBUTTONDBLCLK || (message == WM_MOUSEMOVE && (wp & MK_LBUTTON)) ||
        message == WM_HSCROLL || message == WM_VSCROLL || message == WM_MOUSEWHEEL)) {
        InvalidateRect(hwnd, NULL, FALSE);
    }
    switch (message) {
    case WM_PAINT:
        if (edit->attributedCue && !GetWindowTextLengthW(hwnd)) {
            PAINTSTRUCT paint;
            HDC dc = BeginPaint(hwnd, &paint);
            paintAttributedCue(edit, dc);
            EndPaint(hwnd, &paint);
            return 0;
        }
        if ((edit->focusRing || edit->customSelection) && GetFocus() == hwnd) {
            const LRESULT result = DefSubclassProc(hwnd, message, wp, lp);
            HDC dc = GetDC(hwnd);
            if (dc) { paintSelection(edit, dc); paintEditFocus(edit, dc); ReleaseDC(hwnd, dc); }
            return result;
        }
        break;
    case WM_PRINTCLIENT:
        if (edit->attributedCue && !GetWindowTextLengthW(hwnd)) {
            paintAttributedCue(edit, (HDC)wp);
            return 0;
        }
        if (edit->customSelection && (HDC)wp != edit->selectionMaskDC) {
            LRESULT result = DefSubclassProc(hwnd, message, wp, lp);
            paintSelection(edit, (HDC)wp);
            return result;
        }
        break;
    case WM_NCDESTROY:
        edit->hwnd = NULL;
        RemoveWindowSubclass(hwnd, textEditProc, id);
        break;
    case WM_SETFOCUS:
    case WM_KILLFOCUS: {
        edit->notifying++;
        LRESULT result = DefSubclassProc(hwnd, message, wp, lp);
        if (message == WM_SETFOCUS && edit->caretRGB >= 0) updateEditCaret(edit);
        InvalidateRect(hwnd, NULL, FALSE);
        notifyTextEdit(edit, message == WM_SETFOCUS ? CraTextFocused : CraTextBlurred, 0, 0, NULL);
        edit->notifying--;
        if (edit->closed && !edit->notifying) disposeTextEdit(edit);
        return result;
    }
    case WM_IME_STARTCOMPOSITION:
        edit->composing = TRUE;
        break;
    case WM_IME_ENDCOMPOSITION: {
        // Let the native editor finish updating the committed composition.
        edit->notifying++;
        LRESULT result = DefSubclassProc(hwnd, message, wp, lp);
        edit->composing = FALSE;
        reportTextChange(edit);
        edit->notifying--;
        if (edit->closed && !edit->notifying) disposeTextEdit(edit);
        return result;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN: {
        if (edit->composing || wp == VK_PROCESSKEY || wp == VK_PACKET ||
            keyPressed(VK_LWIN) || keyPressed(VK_RWIN) ||
            (keyPressed(VK_CONTROL) && keyPressed(VK_RMENU))) break;
        unsigned charCode = 0;
        switch (wp) {
        case VK_RETURN: charCode = '\r'; break;
        case VK_ESCAPE: charCode = 27; break;
        case VK_TAB: charCode = '\t'; break;
        case VK_BACK: charCode = '\b'; break;
        case VK_UP: case VK_DOWN: case VK_RIGHT: case VK_END: break;
        default:
            if (!keyPressed(VK_CONTROL) || (wp != 'A' && wp != 'J' && wp != 'K' && wp != 'Y' && wp != 'Z'))
                return DefSubclassProc(hwnd, message, wp, lp);
            charCode = (unsigned)(wp - 'A' + 1);
            break;
        }
        CraHostEvent event = eventFor(edit->parent, CraKeyDown);
        addInputMetadata(&event);
        edit->notifying++;
        int handled = notifyTextEdit(edit, CraTextKey, (unsigned)wp, event.keyModifiers, NULL);
        if (handled) edit->ignoreChar = charCode;
        BOOL closed = edit->closed;
        edit->notifying--;
        if (closed && !edit->notifying) disposeTextEdit(edit);
        if (handled || closed) return 0;
        break;
    }
    case WM_CHAR:
    case WM_SYSCHAR: {
        if (edit->ignoreChar) {
            unsigned ignored = edit->ignoreChar;
            edit->ignoreChar = 0;
            if (wp == ignored) return 0;
        }
        const unsigned previous = edit->typingChar;
        edit->typingChar = (unsigned)wp;
        edit->notifying++;
        LRESULT result = DefSubclassProc(hwnd, message, wp, lp);
        edit->typingChar = previous;
        edit->notifying--;
        if (edit->closed && !edit->notifying) disposeTextEdit(edit);
        return result;
    }
    }
    return DefSubclassProc(hwnd, message, wp, lp);
}

CraTextEdit *craTextEditOpen(void *parent, int multiline, int scrollable, CraTextEditCallback callback, void *context) {
    if (!parent || !callback || GetWindowThreadProcessId(parent, NULL) != GetCurrentThreadId()) return NULL;
    CraTextEdit *edit = calloc(1, sizeof(*edit));
    if (!edit) return NULL;
    edit->parent = parent;
    edit->callback = callback;
    edit->context = context;
    edit->textRGB = -1;
    edit->backgroundRGB = -1;
    edit->caretRGB = -1;
    edit->multiline = multiline != 0;
    DWORD style = WS_CHILD | WS_TABSTOP;
    if (multiline) style |= ES_MULTILINE | ES_WANTRETURN | (scrollable ? ES_AUTOVSCROLL : 0);
    else if (scrollable) style |= ES_AUTOHSCROLL;
    edit->hwnd = CreateWindowExW(0, L"EDIT", L"", style, 0, 0, 0, 0,
                                 edit->parent, NULL, GetModuleHandleW(NULL), NULL);
    if (edit->hwnd && SetWindowSubclass(edit->parent, textParentProc, (UINT_PTR)edit, (DWORD_PTR)edit) &&
        SetWindowSubclass(edit->hwnd, textEditProc, textEditSubclass, (DWORD_PTR)edit)) return edit;
    craTextEditClose(edit);
    return NULL;
}

void craTextEditClose(CraTextEdit *edit) {
    if (!edit || edit->closed) return;
    edit->closed = TRUE;
    edit->notifying++;
    if (edit->parent) RemoveWindowSubclass(edit->parent, textParentProc, (UINT_PTR)edit);
    if (edit->hwnd) DestroyWindow(edit->hwnd);
    edit->notifying--;
    if (!edit->notifying) disposeTextEdit(edit);
}

void craTextEditPlace(CraTextEdit *edit, int x, int y, int width, int height, CraRect clip) {
    if (!edit || !edit->hwnd) return;
    if (width <= 0 || height <= 0 || clip.width <= 0 || clip.height <= 0) {
        ShowWindow(edit->hwnd, SW_HIDE);
        return;
    }
    HWND hwnd = edit->hwnd;
    SetWindowPos(hwnd, NULL, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
    if (clip.x <= x && clip.y <= y && clip.x + clip.width >= x + width && clip.y + clip.height >= y + height) {
        HRGN existing = CreateRectRgn(0, 0, 0, 0);
        if (existing) {
            if (GetWindowRgn(hwnd, existing) != ERROR) SetWindowRgn(hwnd, NULL, TRUE);
            DeleteObject(existing);
        }
    } else {
        RECT desired = { (LONG)clip.x - x, (LONG)clip.y - y,
                         (LONG)(clip.x + clip.width) - x, (LONG)(clip.y + clip.height) - y };
        HRGN region = CreateRectRgnIndirect(&desired);
        if (region && !SetWindowRgn(hwnd, region, TRUE)) DeleteObject(region);
    }
    if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    if (!edit->drawsBackground) invalidateHostRect(edit->parent, NULL, FALSE);
}

int craTextEditFocus(CraTextEdit *edit) {
    if (!edit || !edit->hwnd || !IsWindowVisible(edit->hwnd) || GetForegroundWindow() != edit->parent) return 0;
    HWND hwnd = edit->hwnd;
    if (GetFocus() != hwnd) SetFocus(hwnd);
    return GetFocus() == hwnd;
}

int craTextEditHasFocus(CraTextEdit *edit) { return edit && edit->hwnd && GetFocus() == edit->hwnd; }

int craTextEditHasMarkedText(CraTextEdit *edit) {
    if (!edit || !edit->hwnd || !edit->composing) return 0;
    HIMC input = ImmGetContext(edit->hwnd);
    if (!input) return 0;
    LONG bytes = ImmGetCompositionStringW(input, GCS_COMPSTR, NULL, 0);
    ImmReleaseContext(edit->hwnd, input);
    return bytes > 0;
}

void craTextEditResign(CraTextEdit *edit) {
    if (edit && edit->parent && edit->hwnd && GetFocus() == edit->hwnd) SetFocus(edit->parent);
}

void craTextEditSetText(CraTextEdit *edit, const uint16_t *text) {
    if (!edit || !edit->hwnd) return;
    edit->changing = TRUE;
    SetWindowTextW(edit->hwnd, (const wchar_t *)text);
    edit->changing = FALSE;
}

void craTextEditSetOptions(CraTextEdit *edit, const CraTextEditOptions *options) {
    if (!edit || !edit->hwnd || !options) return;
    HWND hwnd = edit->hwnd;
    if (options->fontPixels != edit->fontPixels || options->fontWeight != edit->fontWeight ||
        options->monospaced != edit->monospaced) {
        HFONT font = makeEditFont(options->fontPixels, options->fontWeight, options->monospaced);
        if (font) {
            SendMessageW(hwnd, WM_SETFONT, (WPARAM)font, TRUE);
            if (edit->font) DeleteObject(edit->font);
            edit->font = font;
            edit->fontPixels = options->fontPixels;
            edit->fontWeight = options->fontWeight;
            edit->monospaced = options->monospaced;
        }
    }
    LONG_PTR current = GetWindowLongPtrW(hwnd, GWL_STYLE);
    LONG_PTR style = options->bordered ? current | WS_BORDER : current & ~(LONG_PTR)WS_BORDER;
    if (style != current) {
        SetWindowLongPtrW(hwnd, GWL_STYLE, style);
        SetWindowPos(hwnd, NULL, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }
    if (!!(style & ES_READONLY) != !!options->readOnly) SendMessageW(hwnd, EM_SETREADONLY, options->readOnly != 0, 0);
    const wchar_t *placeholder = (const wchar_t *)options->placeholder;
    if (edit->cueFont) DeleteObject(edit->cueFont);
    free(edit->attributedCue);
    edit->cueFont = NULL;
    edit->attributedCue = NULL;
    edit->textRGB = options->textRGB;
    edit->focusRing = options->focusRing != 0;
    if (edit->drawsBackground && !options->drawsBackground) invalidateHostRect(edit->parent, NULL, FALSE);
    edit->drawsBackground = options->drawsBackground != 0;
    if (edit->backgroundRGB != options->backgroundRGB) {
        if (edit->background) DeleteObject(edit->background);
        edit->background = options->backgroundRGB < 0 ? NULL : CreateSolidBrush(textEditColor(options->backgroundRGB));
        edit->backgroundRGB = options->backgroundRGB;
    }
    if (edit->drawsBackground && edit->inheritedBackground) {
        DeleteObject(edit->inheritedBackground);
        edit->inheritedBackground = NULL;
    }
    if ((edit->multiline || options->cueRGB >= 0) && placeholder && *placeholder) {
        edit->attributedCue = _wcsdup(placeholder);
        edit->cueFont = makeEditFont(options->cuePixels, options->cueWeight, options->cueMonospaced);
        edit->cueRGB = options->cueRGB >= 0 ? options->cueRGB : 0x808080;
    }
    if (!edit->multiline) SendMessageW(hwnd, EM_SETCUEBANNER, TRUE, (LPARAM)placeholder);
    SendMessageW(hwnd, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, MAKELPARAM(0, 0));
    InvalidateRect(hwnd, NULL, TRUE);
}

void craTextEditSelection(CraTextEdit *edit, uint32_t *start, uint32_t *end) {
    if (start) *start = 0;
    if (end) *end = 0;
    if (edit && edit->hwnd) SendMessageW(edit->hwnd, EM_GETSEL, (WPARAM)start, (LPARAM)end);
}

void craTextEditSetSelection(CraTextEdit *edit, uint32_t start, uint32_t end) {
    if (edit && edit->hwnd) SendMessageW(edit->hwnd, EM_SETSEL, start, end);
}


int craTextEditCommand(CraTextEdit *edit, enum CraEditCommand command) {
    if (!craTextEditHasFocus(edit)) return 0;
    HWND hwnd = edit->hwnd;
    switch (command) {
    case CraEditCopy: SendMessageW(hwnd, WM_COPY, 0, 0); break;
    case CraEditCut: SendMessageW(hwnd, WM_CUT, 0, 0); break;
    case CraEditPaste: SendMessageW(hwnd, WM_PASTE, 0, 0); break;
    case CraEditDelete: SendMessageW(hwnd, WM_CLEAR, 0, 0); break;
    case CraEditSelectAll: SendMessageW(hwnd, EM_SETSEL, 0, -1); break;
    default: return 0;
    }
    return 1;
}

void craTextEditSelectAllAtStart(CraTextEdit *edit) {
    if (!edit || !edit->hwnd) return;
    SendMessageW(edit->hwnd, EM_SETSEL, GetWindowTextLengthW(edit->hwnd), 0);
    SendMessageW(edit->hwnd, EM_SCROLLCARET, 0, 0);
}

static LRESULT CALLBACK releaseHelpText(HWND tip, UINT message, WPARAM wparam, LPARAM lparam,
                                      UINT_PTR id, DWORD_PTR ref) {
    if (message == WM_NCDESTROY) {
        RemoveWindowSubclass(tip, releaseHelpText, id);
        void *text = RemovePropW(tip, L"CraHelpText");
        LRESULT result = DefSubclassProc(tip, message, wparam, lparam);
        free(text);
        return result;
    }
    return DefSubclassProc(tip, message, wparam, lparam);
}

// One tracked tooltip per host, created on the same UI thread as its owner.
void *craShowHelp(void *rawOwner, const uint16_t *text) {
    HWND owner = rawOwner;
    if (!owner || !text || !text[0] || GetForegroundWindow() != owner) return NULL;
    POINT cursor;
    if (!GetCursorPos(&cursor) || GetAncestor(WindowFromPoint(cursor), GA_ROOT) != owner) return NULL;
    const INITCOMMONCONTROLSEX controls = { .dwSize = sizeof(controls), .dwICC = ICC_TAB_CLASSES };
    if (!InitCommonControlsEx(&controls)) return NULL;
    HWND tip = CreateWindowExW(WS_EX_TOPMOST | WS_EX_NOACTIVATE, TOOLTIPS_CLASSW, NULL,
                               WS_POPUP | TTS_NOPREFIX | TTS_ALWAYSTIP, CW_USEDEFAULT, CW_USEDEFAULT,
                               CW_USEDEFAULT, CW_USEDEFAULT, owner, NULL, GetModuleHandleW(NULL), NULL);
    if (!tip) return NULL;
    wchar_t *copy = _wcsdup((const wchar_t *)text);
    if (!copy || !SetPropW(tip, L"CraHelpText", copy)) {
        free(copy);
        DestroyWindow(tip);
        return NULL;
    }

    if (!SetWindowSubclass(tip, releaseHelpText, 1, 0)) {
        RemovePropW(tip, L"CraHelpText");
        free(copy);
        DestroyWindow(tip);
        return NULL;
    }
    // The hosted process may use Comctl32 v5, whose tooltip rejects the v6 structure size.
    TOOLINFOW tool = { .cbSize = TTTOOLINFOW_V2_SIZE, .uFlags = TTF_IDISHWND | TTF_TRACK | TTF_ABSOLUTE,
                      .hwnd = owner, .uId = (UINT_PTR)owner, .lpszText = copy };
    if (!SendMessageW(tip, TTM_ADDTOOLW, 0, (LPARAM)&tool)) {
        DestroyWindow(tip);
        return NULL;
    }
    SendMessageW(tip, TTM_SETMAXTIPWIDTH, 0, MulDiv(360, GetDpiForWindow(owner), 96));
    SendMessageW(tip, TTM_TRACKPOSITION, 0, MAKELPARAM(cursor.x + 12, cursor.y + 20));
    SendMessageW(tip, TTM_TRACKACTIVATE, TRUE, (LPARAM)&tool);
    return tip;
}

void craHideHelp(void *rawTip) {
    HWND tip = rawTip;
    if (tip && GetPropW(tip, L"CraHelpText")) DestroyWindow(tip);
}
