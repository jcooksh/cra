#ifndef CRA_WEB_VIEW_HOST_H
#define CRA_WEB_VIEW_HOST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraWebView CraWebView;
typedef struct CraWebViewPopupRequest CraWebViewPopupRequest;

// All calls and callbacks run on the HWND's COM STA thread. Callback text is UTF-16 and
// belongs to the callback only. Status-returning operations return an HRESULT.
enum {
    CraWebViewReady = 1,          // text: Evergreen Runtime version
    CraWebViewError = 2,          // text: failing operation; detail: HRESULT
    CraWebViewSource = 3,         // text: committed URL
    CraWebViewTitle = 4,          // text: document title
    CraWebViewHistory = 5,        // detail: bit 0 can go back, bit 1 can go forward
    CraWebViewLoading = 6,        // detail: 1 started, 0 finished; text: URL on start
    CraWebViewNewWindow = 7,      // text: URL; only emitted when no popup callback is set
    CraWebViewFullScreen = 8,     // detail: 1 entered, 0 exited
    CraWebViewWindowClose = 9,
    CraWebViewDownload = 10,     // text: download destination
    CraWebViewRuntimeUpdate = 11,
    CraWebViewProcessFailed = 12, // detail: COREWEBVIEW2_PROCESS_FAILED_KIND
    CraWebViewNavigationComplete = 13, // detail: 0 success, or COREWEBVIEW2_WEB_ERROR_STATUS
    CraWebViewAudio = 14,        // detail: bit 0 audible, bit 1 muted
};

enum {
    CraWebViewKeyShift = 1,
    CraWebViewKeyControl = 2,
    CraWebViewKeyAlt = 4,
    CraWebViewKeyRepeat = 8,
};

typedef void (*CraWebViewEventCallback)(void *context, CraWebView *view, int32_t event,
    const uint16_t *text, int32_t detail);
typedef int32_t (*CraWebViewAcceleratorCallback)(void *context, CraWebView *view,
    uint32_t virtualKey, uint32_t modifiers);
typedef void (*CraWebViewPopupCallback)(void *context, CraWebView *opener, const uint16_t *url,
    CraWebViewPopupRequest *request);
typedef void (*CraWebViewScriptCallback)(void *context, int32_t status, const uint16_t *json);

CraWebView *CraWebViewCreate(void *parentHwnd, const uint16_t *dataFolder,
    const uint16_t *profileName, int32_t isPrivate, CraWebViewEventCallback callback, void *context);
// Call from the popup callback itself. The new view shares the opener's profile and receives
// the pending navigation from WebView2. The request pointer expires when the callback returns.
CraWebView *CraWebViewCreatePopup(void *parentHwnd, CraWebViewPopupRequest *request,
    CraWebViewEventCallback callback, void *context);
void CraWebViewDestroy(CraWebView *view);
void CraWebViewSetPopupCallback(CraWebView *view, CraWebViewPopupCallback callback);
void CraWebViewSetAcceleratorCallback(CraWebView *view, CraWebViewAcceleratorCallback callback);

int32_t CraWebViewSetBounds(CraWebView *view, int32_t x, int32_t y, int32_t width, int32_t height);
int32_t CraWebViewSetVisible(CraWebView *view, int32_t visible);
int32_t CraWebViewNavigate(CraWebView *view, const uint16_t *url);
int32_t CraWebViewBack(CraWebView *view);
int32_t CraWebViewForward(CraWebView *view);
int32_t CraWebViewReload(CraWebView *view);
int32_t CraWebViewStop(CraWebView *view);
int32_t CraWebViewFocus(CraWebView *view);
int32_t CraWebViewPrint(CraWebView *view);
int32_t CraWebViewShowDevTools(CraWebView *view);
int32_t CraWebViewShowDownloads(CraWebView *view);
int32_t CraWebViewSetMuted(CraWebView *view, int32_t muted);
int32_t CraWebViewSetZoom(CraWebView *view, double factor);
// For trusted app scripts only. A failed HRESULT means no completion callback was registered.
int32_t CraWebViewExecuteScript(CraWebView *view, const uint16_t *script,
    CraWebViewScriptCallback callback, void *context);

#ifdef __cplusplus
}
#endif

#endif
