#ifndef CRA_WINDOWS_HOSTED_AUDIO_WIN_H_
#define CRA_WINDOWS_HOSTED_AUDIO_WIN_H_

struct CraWindowsPage;

extern "C" {
// Only for a live hosted page on Chromium's UI thread.
__declspec(dllexport) int __cdecl CraSetHostedAudioMuted(CraWindowsPage* page,
                                                        int muted);
// Returns -1 for a retired or invalid page, otherwise 0 or 1.
__declspec(dllexport) int __cdecl CraHostedAudioMuted(CraWindowsPage* page);
__declspec(dllexport) int __cdecl
CraHostedSoundUncontrollable(CraWindowsPage* page);
}

#endif  // CRA_WINDOWS_HOSTED_AUDIO_WIN_H_
