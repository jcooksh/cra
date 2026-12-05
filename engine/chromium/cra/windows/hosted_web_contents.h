#ifndef CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_
#define CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraWindowsPage CraWindowsPage;

// Runs on Chromium's UI thread after the hosted engine reports ready. The
// caller supplies a loaded profile's directory name, or NULL for Default.
// A missing profile fails without opening a page in another profile.
__declspec(dllexport) CraWindowsPage* __cdecl CraCreateHostedWebContents(
    const wchar_t* profile_folder,
    int off_the_record);

// A borrowed WebContents for immediate UI-thread use. The tab strip owns the
// page. This returns NULL if it has closed, including during engine shutdown.
__declspec(dllexport) void* __cdecl CraGetHostedWebContents(CraWindowsPage* page);

enum CraPageNavigation {
  CraPageLoad,
  CraPageGoBack,
  CraPageGoForward,
  CraPageReload,
  CraPageReloadIgnoringCache,
  CraPageStop,
};

// `utf8_url` is used for CraPageLoad. Returns 1 when Chromium accepted the
// requested action. The page's renderer may finish or fail asynchronously.
__declspec(dllexport) int __cdecl CraNavigateHostedWebContents(
    CraWindowsPage* page,
    enum CraPageNavigation action,
    const char* utf8_url);

// Requests a normal Chromium tab close, including any beforeunload prompt.
__declspec(dllexport) void __cdecl CraCloseHostedWebContents(CraWindowsPage* page);

// Releases the handle. Valid on the host thread after ChromeMain returns.
// Releasing the handle does not close the tab.
__declspec(dllexport) void __cdecl CraReleaseHostedWebContents(CraWindowsPage* page);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_
