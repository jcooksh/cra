#ifndef CRA_WINDOWS_PAGE_VIEWPORT_WIN_H_
#define CRA_WINDOWS_PAGE_VIEWPORT_WIN_H_

#include <stdint.h>

// Resolve these functions from the same chrome.dll that owns the WebContents.
// Call on Chromium's UI thread. Pass a live, marked Cra WebContents and a raw
// HWND in this process owned by the same thread. The app retains its parent
// window and clips its own painting against the native child.
//
// Attach starts hidden, borrows the page, and creates one child HWND per page.
// Bounds are positive-sized rectangles in the parent's client pixels. A
// repeated attach to that HWND resizes the existing viewport. Detach before
// moving a page to another HWND. Page destruction also destroys its viewport.
// Asked synchronously, before activation, only for left clicks in the hosted
// page. A zero reply consumes the activating press. Null removes the callback.
typedef int(__cdecl* CraHostedFirstMouseFn)();
typedef int(__cdecl* CraConfigureHostedFirstMouseFn)(CraHostedFirstMouseFn);
typedef int(__cdecl* CraHostedPointerFn)(void* window, int* type, double* x,
                                        double* y, unsigned* modifiers,
                                        double event_age, int event_number);
typedef int(__cdecl* CraConfigureHostedPointerFn)(CraHostedPointerFn);
// Offers only a focused hosted page's Ctrl zoom chords to its owning Cra menu.
typedef int(__cdecl* CraHostedZoomKeyFn)(void* window, unsigned key, int shifted,
                                         int repeat);
typedef int(__cdecl* CraConfigureHostedZoomKeysFn)(CraHostedZoomKeyFn);

typedef int(__cdecl* CraAttachWindowsViewportFn)(void* web_contents,
                                                 void* parent_hwnd,
                                                 int32_t x,
                                                 int32_t y,
                                                 int32_t width,
                                                 int32_t height);
typedef int(__cdecl* CraResizeWindowsViewportFn)(void* web_contents,
                                                 int32_t x,
                                                 int32_t y,
                                                 int32_t width,
                                                 int32_t height);
typedef int(__cdecl* CraShowWindowsViewportFn)(void* web_contents, int visible);
typedef int(__cdecl* CraDetachWindowsViewportFn)(void* web_contents);
// Focus the visible embedded page only while its Cra parent is foreground.
// Release focus to the parent only when the focus belongs to this viewport.
typedef int(__cdecl* CraFocusWindowsViewportFn)(void* web_contents, int focused);

enum CraFocusedPageEdit { kCraCheckFocus, kCraUndo, kCraRedo, kCraCut, kCraCopy,
                          kCraPaste, kCraPasteAndMatchStyle, kCraDelete, kCraSelectAll };
typedef int(__cdecl* CraRunFocusedPageEditFn)(void* web_contents, int command);

typedef int(__cdecl* CraExitWindowsViewportFullscreenFn)(void* web_contents);

#ifdef __cplusplus
namespace cra {
void InstallWindowsHostedFullscreenHooks();
}
#endif

#endif  // CRA_WINDOWS_PAGE_VIEWPORT_WIN_H_
