#ifndef CRA_WINDOWS_HOSTED_WEBSITE_APPEARANCE_H_
#define CRA_WINDOWS_HOSTED_WEBSITE_APPEARANCE_H_

#ifdef __cplusplus
extern "C" {
#endif

typedef void(__cdecl* CraHostedWebsiteAppearanceChanged)(int mode);

// Chromium UI sequence. Modes are System (0), Light (1), and Dark (2).
__declspec(dllexport) int __cdecl CraSetHostedWebsiteAppearance(int mode);
__declspec(dllexport) int __cdecl CraGetHostedWebsiteAppearance();
__declspec(dllexport) void __cdecl CraObserveHostedWebsiteAppearance(
    CraHostedWebsiteAppearanceChanged callback);

#ifdef __cplusplus
}
#endif

#endif  // CRA_WINDOWS_HOSTED_WEBSITE_APPEARANCE_H_
