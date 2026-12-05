#ifndef CRA_WINDOWS_ENGINE_STARTUP_WIN_H_
#define CRA_WINDOWS_ENGINE_STARTUP_WIN_H_

#include <stddef.h>

// The browser host starts with --cra-hosted-browser and --user-data-dir=<path>
// in its native Windows command line, using a canonical, existing directory
// dedicated to Cra. Pass browser URLs and app options to the app separately.
// Resolve CraConfigureEngineLifecycle from chrome.dll and call it before the
// native ChromeMain, then enter with Chromium's native sandbox broker.
// Registration returns 1 on success and 0 for missing callbacks
// or if registration or startup has already happened. The caller retains
// context until ChromeMain returns. Callbacks run once on the browser UI
// thread if startup and shutdown reach their respective browser phases.
typedef void(__cdecl* CraEngineLifecycleCallback)(void* context);
typedef int(__cdecl* CraConfigureEngineLifecycleFn)(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown);

// A Swift host resolves CraConfigureEngineLifecycleWithDispatch and registers
// instead of calling CraConfigureEngineLifecycle. Call on the thread owning
// Swift's main queue, which also enters ChromeMain. Pass the event returned by
// _dispatch_get_main_queue_handle_4CF and _dispatch_main_queue_callback_4CF.
// Keep libdispatch and its event alive until ChromeMain returns. Chrome waits
// on its own duplicate. The host must not also run a main-queue wait loop.
typedef void(__cdecl* CraEngineDispatchCallback)(void* message);
typedef int(__cdecl* CraConfigureEngineLifecycleWithDispatchFn)(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown,
    void* main_queue_event,
    CraEngineDispatchCallback drain_main_queue);

// Install with the native lifecycle before ChromeMain, on the browser owner
// thread. URLs are UTF-8, separated by LF, and copied during registration.
// The callback borrows the received batch only for the duration of the call.
typedef void(__cdecl* CraHostedRelaunchCallback)(void* context,
                                                 const char* urls,
                                                 size_t size);
typedef int(__cdecl* CraConfigureHostedRelaunchFn)(
    void* context,
    CraHostedRelaunchCallback received,
    const char* urls,
    size_t size);

// Validate the native hosted marker and isolated profile in the loaded DLL
// before loading Swift or initializing anything that may use the profile.
// Returns 1 for a valid hosted launch, 0 otherwise. Does not register or seal
// lifecycle state; ChromeMain independently validates the final launch.
typedef int(__cdecl* CraValidateEngineLaunchFn)();

// Returns an owned Win32 handle while the approved profile is free for
// maintenance, or null on contention or validation failure. Close it before
// entering ChromeMain so Chromium's ProcessSingleton can take ownership.
typedef void*(__cdecl* CraAcquireHostedProfileMaintenanceFn)(
    const wchar_t* cache_path);

// Configure the same canonical profile already selected by the native launcher.
// Call after registering lifecycle handlers and before ChromeMain on their UI
// thread. Locale and log file are optional. Returns 1 only on acceptance.
typedef int(__cdecl* CraConfigureHostedStartupFn)(const wchar_t* cache_path,
                                                  const wchar_t* log_path,
                                                  const wchar_t* locale);
// Returns the built-in version string, owned by the loaded Chromium module.
typedef const char*(__cdecl* CraHostedChromiumVersionFn)();

// Replace the extension list before ChromeMain on the registered UI thread.
// Paths and scopes have the same ordering as Cra's shared ExtensionStore.
// On validation failure, none of the proposed extensions is queued.
typedef struct CraHostedExtensionSpec {
  const wchar_t* path;
  const wchar_t* scope;
} CraHostedExtensionSpec;
typedef int(__cdecl* CraConfigureHostedExtensionsFn)(
    const CraHostedExtensionSpec* entries,
    size_t count);

// Publish the original Swift rules JSON on the browser UI thread. Chromium
// stages it only in eligible hosted regular profiles and observes their
// lifetimes. Three zero arguments deactivate and unload the bundled filter.
typedef int(__cdecl* CraPublishHostedFilterFn)(const char* revision,
                                              const char* rules,
                                              size_t size);
// Inspect staging for the current revision: 0 pending, 1 staged, -1 failed.
// When staged, the synchronous visitor receives every scoped rule folder.
// Compare per-profile applied/failed files to confirm the browser update.
typedef void(__cdecl* CraHostedFilterProfileVisitor)(void* context,
                                                     const wchar_t* directory);
typedef int(__cdecl* CraInspectHostedFilterFn)(
    const char* revision,
    void* context,
    CraHostedFilterProfileVisitor visit);

// Resolve from the loaded Chrome DLL. Install quit callbacks during its ready
// callback, then request quit on the browser UI thread. A request returns 1 when
// queued and 0 when it cannot start. Chromium runs beforeunload; cancelled runs
// when Chromium aborts, and accepted runs once its message loop has exited.
// Keep callback context alive until ChromeMain returns.
typedef int(__cdecl* CraConfigureHostedQuitFn)(
    void* context,
    CraEngineLifecycleCallback cancelled,
    CraEngineLifecycleCallback accepted);
typedef int(__cdecl* CraRequestHostedQuitFn)();

#ifdef __cplusplus
namespace base {
class CommandLine;
}

namespace cra {

// Seal registration and validate the loaded browser's profile before Chrome
// starts. Unconfigured Chrome and its child processes keep their startup.
bool PrepareWindowsEngineStartup(base::CommandLine& command_line,
                                 bool has_sandbox_broker);

}  // namespace cra
#endif

#endif  // CRA_WINDOWS_ENGINE_STARTUP_WIN_H_
