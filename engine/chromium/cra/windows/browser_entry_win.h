#ifndef CRA_WINDOWS_BROWSER_ENTRY_WIN_H_
#define CRA_WINDOWS_BROWSER_ENTRY_WIN_H_

#include <stddef.h>
#include <stdint.h>

// CraApp.dll exports CraStartWindowsBrowser with this signature. The launcher
// calls it synchronously on Chromium's browser UI thread after profile checks.
// Swift registers lifecycle callbacks using chrome_module, calls run_engine as
// its message loop, then performs its shutdown before returning an exit code.
// The fields are borrowed for the duration of the entry call. The continuation
// may be invoked once on this thread. The raw Windows command line is unchanged.
// These fields cross a C ABI and remain borrowed for this synchronous call.
#if defined(__clang__)
#define CRA_ENTRY_ABI_POINTER __attribute__((annotate("raw_ptr_exclusion")))
#else
#define CRA_ENTRY_ABI_POINTER
#endif

typedef int(__cdecl* CraRunWindowsEngineFn)(void* context);
typedef struct CraWindowsBrowserStartup {
  uint32_t size;
  CRA_ENTRY_ABI_POINTER void* chrome_module;
  const wchar_t* native_command_line;
  CraRunWindowsEngineFn run_engine;
  CRA_ENTRY_ABI_POINTER void* context;
  int32_t process_notified_exit_code;
} CraWindowsBrowserStartup;
typedef int(__cdecl* CraStartWindowsBrowserFn)(
    const CraWindowsBrowserStartup* startup);

#undef CRA_ENTRY_ABI_POINTER

#ifdef __cplusplus
namespace cra {

struct WindowsBrowserLaunchErrors {
  int invalid_launch;
  int missing_data;
  int process_notified;
};

// The caller supplies the fully qualified path to CraApp.dll beside the EXE
// and a continuation bound to Chromium's initialized sandbox broker.
int RunHostedWindowsBrowser(void* chrome_module,
                            const wchar_t* app_path,
                            void (*before_entry)(),
                            CraRunWindowsEngineFn engine,
                            void* engine_context,
                            WindowsBrowserLaunchErrors errors);

}  // namespace cra
#endif

#endif  // CRA_WINDOWS_BROWSER_ENTRY_WIN_H_
