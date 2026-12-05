#ifndef CRA_WINDOWS_HOSTED_TRANSLATE_WIN_H_
#define CRA_WINDOWS_HOSTED_TRANSLATE_WIN_H_

#ifdef __cplusplus
namespace content {
class WebContents;
}

namespace cra {
bool RequestHostedPageTranslation(content::WebContents* contents);
}
extern "C" {
#endif

typedef struct CraWindowsPage CraWindowsPage;

typedef void(__cdecl* CraHostedTranslateReply)(void* context,
                                               const char* result,
                                               const char* error);
typedef void(__cdecl* CraHostedTranslateEvent)(void* context,
                                               const char* url,
                                               const char* state_json);

// Runs one of the shared Cra.* translation methods on Chromium's UI thread.
// Reply strings are borrowed during the synchronous visit. Returns zero for
// an invalid page or unsupported method without calling reply.
__declspec(dllexport) int __cdecl CraRunHostedTranslation(
    CraWindowsPage* page,
    const char* method,
    const char* params_json,
    void* context,
    CraHostedTranslateReply reply);

// Registers page-scoped translation events on Chromium's UI thread.
// A null state_json identifies the page context menu's Translate command.
// Passing a null callback unregisters the observer.
__declspec(dllexport) int __cdecl CraObserveHostedTranslation(
    CraWindowsPage* page,
    void* context,
    CraHostedTranslateEvent callback);

#ifdef __cplusplus
}
#endif

#endif  // CRA_WINDOWS_HOSTED_TRANSLATE_WIN_H_
