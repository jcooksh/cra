#ifndef CRA_WINDOWS_HOSTED_PLUGIN_FETCH_H_
#define CRA_WINDOWS_HOSTED_PLUGIN_FETCH_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraHostedPluginFetch CraHostedPluginFetch;
typedef void(__cdecl* CraHostedPluginFetchReply)(void* context, int status,
                                                const char* final_url,
                                                const char* mime_type,
                                                const uint8_t* body,
                                                size_t body_size);

// Starts one GET on Chromium's UI thread in the specified loaded regular
// profile (NULL for Default). Headers are a UTF-8 JSON string dictionary.
// Redirects are returned without making the next request. Reply arguments are
// borrowed until the callback returns. NULL means the request was refused.
__declspec(dllexport) CraHostedPluginFetch* __cdecl CraStartHostedPluginFetch(
    const wchar_t* folder, const char* url, const uint8_t* headers,
    size_t headers_size, void* context, CraHostedPluginFetchReply reply);

// The original app's live preview GET follows ordinary HTTP(S) redirects in
// Chromium. It uses the same loaded profile, ownership and callback contract.
__declspec(dllexport) CraHostedPluginFetch* __cdecl CraStartHostedPreviewFetch(
    const wchar_t* folder, const char* url, const uint8_t* headers,
    size_t headers_size, void* context, CraHostedPluginFetchReply reply);

// Releases the caller-owned request on Chromium's UI thread. Cancels an
// in-progress load and suppresses any pending reply.
__declspec(dllexport) void __cdecl CraReleaseHostedPluginFetch(
    CraHostedPluginFetch* request);

#ifdef __cplusplus
}
#endif

#endif  // CRA_WINDOWS_HOSTED_PLUGIN_FETCH_H_
