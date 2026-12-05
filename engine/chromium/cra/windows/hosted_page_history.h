#ifndef CRA_WINDOWS_HOSTED_PAGE_HISTORY_H_
#define CRA_WINDOWS_HOSTED_PAGE_HISTORY_H_

#include "cra/windows/hosted_web_contents.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef void(__cdecl* CraPageHistoryReply)(void* context, const char* json_utf8);

// Called on Chromium's UI thread. Returns 1 and calls reply synchronously with
// Cra.getHistory's JSON. The string is borrowed for the duration of reply.
// Refuses incognito pages.
__declspec(dllexport) int __cdecl CraReadHostedPageHistory(
    CraWindowsPage* page,
    void* context,
    CraPageHistoryReply reply);

// Restores a non-private page before its first load. The saved current entry
// must match expected_url. Returns the restored count, or zero on refusal so
// the host can load its originally requested URL as usual.
__declspec(dllexport) int __cdecl CraRestoreHostedPageHistory(
    CraWindowsPage* page,
    const char* history_base64,
    int index,
    const char* expected_url);

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CRA_WINDOWS_HOSTED_PAGE_HISTORY_H_
