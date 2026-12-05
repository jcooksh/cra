#ifndef CRA_WINDOWS_HOSTED_DOWNLOADS_H_
#define CRA_WINDOWS_HOSTED_DOWNLOADS_H_

#include <stdint.h>

#include "cra/windows/hosted_web_contents.h"

#ifdef __cplusplus
extern "C" {
#endif

// State: in progress (0), complete (1), cancelled (2), interrupted (3).
// Strings are UTF-8 and borrowed for this call. IDs are unique across
// profiles for the life of the engine. A zero page token means its source
// closed. The profile folder is null for off-the-record downloads.
typedef void(__cdecl* CraHostedDownloadObserver)(
    uintptr_t page_token,
    uint32_t download_id,
    int state,
    int paused,
    int off_the_record,
    const char* profile_folder,
    const char* url,
    const char* path,
    const char* suggested_name,
    int64_t received,
    int64_t total,
    int percent);

// UI-thread only. The token is a unique application page identity. Register
// before navigation, and unwatch before releasing the page handle.
__declspec(dllexport) int __cdecl CraWatchHostedDownloads(
    CraWindowsPage* page,
    uintptr_t page_token,
    CraHostedDownloadObserver observer);
__declspec(dllexport) void __cdecl CraUnwatchHostedDownloads(uintptr_t page_token);

// Control an observed download still in progress. Action: pause (0), resume
// (1), cancel (2). Must run on Chromium's UI thread.
__declspec(dllexport) int __cdecl CraControlHostedDownload(uint32_t download_id,
                                                           int action);
// The request applies to ordinary downloads from a registered regular page.
// Profile folder and name are borrowed UTF-16 strings. Complete each request
// on Chromium's UI thread. Result: cancel (0), path (1), Chromium picker (2).
typedef void(__cdecl* CraHostedDownloadDestinationRequest)(
    uint32_t request,
    const wchar_t* profile_folder,
    const wchar_t* suggested_name);
__declspec(dllexport) void __cdecl CraSetHostedDownloadDestination(
    CraHostedDownloadDestinationRequest handler);
__declspec(dllexport) void __cdecl CraReplyHostedDownloadDestination(
    uint32_t request,
    int result,
    const wchar_t* path);
__declspec(dllexport) void __cdecl CraStopHostedDownloads(void);

#ifdef __cplusplus
}
#endif

#endif  // CRA_WINDOWS_HOSTED_DOWNLOADS_H_
