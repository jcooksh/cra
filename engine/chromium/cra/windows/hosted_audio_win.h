#ifndef CRA_WINDOWS_HOSTED_AUDIO_WIN_H_
#define CRA_WINDOWS_HOSTED_AUDIO_WIN_H_

struct CraWindowsPage;

extern "C" {
using CraHostedMediaSessionEvent =
    void(__cdecl*)(void* context, int state, int controllable);
using CraHostedMediaSessionReply =
    void(__cdecl*)(void* context, const char* json);

// Only for a live hosted page on Chromium's UI thread.
__declspec(dllexport) int __cdecl CraSetHostedAudioMuted(CraWindowsPage* page,
                                                        int muted);
// Returns -1 for a retired or invalid page, otherwise 0 or 1.
__declspec(dllexport) int __cdecl CraHostedAudioMuted(CraWindowsPage* page);
__declspec(dllexport) int __cdecl
CraHostedSoundUncontrollable(CraWindowsPage* page);

// State follows CraMediaSessionState (0 inactive through 3 suspended). State
// -1 reports changed media controls. A null context and callback unregister.
__declspec(dllexport) int __cdecl CraObserveHostedMediaSession(
    CraWindowsPage* page,
    void* context,
    CraHostedMediaSessionEvent callback);

// Null action reads the page's controls. An explicit supported action calls a
// handler only if the page registered it. The reply is valid during the call.
__declspec(dllexport) int __cdecl CraHostedMediaSession(
    CraWindowsPage* page,
    const char* action,
    void* context,
    CraHostedMediaSessionReply callback);
}

#endif  // CRA_WINDOWS_HOSTED_AUDIO_WIN_H_
