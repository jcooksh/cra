#ifndef CRA_WINDOWS_ENGINE_STARTUP_WIN_H_
#define CRA_WINDOWS_ENGINE_STARTUP_WIN_H_

// Resolve CraConfigureEngineLifecycle from chrome.dll and call it before the
// native ChromeMain. It returns 1 on registration and 0 for missing callbacks
// or if registration or startup has already happened. The caller retains
// context until ChromeMain returns. Callbacks run once on the browser UI
// thread if startup and shutdown reach their respective browser phases.
typedef void(__cdecl* CraEngineLifecycleCallback)(void* context);
typedef int(__cdecl* CraConfigureEngineLifecycleFn)(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown);

#ifdef __cplusplus
namespace cra {

void SealWindowsEngineLifecycle();

}  // namespace cra
#endif

#endif  // CRA_WINDOWS_ENGINE_STARTUP_WIN_H_
