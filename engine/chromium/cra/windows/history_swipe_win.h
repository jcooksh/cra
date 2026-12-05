#ifndef CRA_WINDOWS_HISTORY_SWIPE_WIN_H_
#define CRA_WINDOWS_HISTORY_SWIPE_WIN_H_

// Resolve CraSetHistorySwipeHandler from chrome.dll. Call on Chromium's UI
// thread with the live WebContents of a Cra-hosted page. Passing a null
// callback clears that page's registration. Keep context alive until it is
// cleared or the WebContents is destroyed.
//
// With perform == 0, return whether the visible page can close to its
// referrer. This query must not mutate the page. With perform == 1, recheck
// the page's pane and perform its close, returning whether it was handled.
// Chromium delivers the second call after its gesture event has returned.
typedef int(__cdecl* CraHistorySwipeCallback)(void* context, int perform);
typedef int(__cdecl* CraSetHistorySwipeHandlerFn)(
    void* web_contents,
    void* context,
    CraHistorySwipeCallback callback);

#endif  // CRA_WINDOWS_HISTORY_SWIPE_WIN_H_
