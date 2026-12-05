#ifndef CRA_WINDOWS_PAGE_SCREENSHOT_WIN_H_
#define CRA_WINDOWS_PAGE_SCREENSHOT_WIN_H_

#include <stddef.h>

#include "cra/windows/hosted_web_contents.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraHostedScreenshotRequest CraHostedScreenshotRequest;

// Chromium's result or error JSON. Strings are borrowed during the callback.
typedef void(__cdecl* CraHostedScreenshotReply)(void* context,
                                                const char* result,
                                                const char* error);

// Requests Page.captureScreenshot for this hosted page on Chromium's UI
// thread. Params are the standard CDP JSON object, copied by this call.
// An accepted request completes asynchronously, at most once. NULL means no
// request was accepted. Only one capture can be in flight for a page. The
// caller keeps context live until the reply or request release.
__declspec(dllexport) CraHostedScreenshotRequest* __cdecl
CraCaptureHostedScreenshot(CraWindowsPage* page,
                           const char* params,
                           size_t params_size,
                           void* context,
                           CraHostedScreenshotReply callback);

// Releases the request on the thread that created it and suppresses a pending
// reply. This is also valid on the same thread after ChromeMain returns.
__declspec(dllexport) void __cdecl CraReleaseHostedScreenshot(
    CraHostedScreenshotRequest* request);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CRA_WINDOWS_PAGE_SCREENSHOT_WIN_H_
