#include "cra/windows/browser_entry_win.h"

#include <windows.h>

#include "base/memory/raw_ptr_exclusion.h"

namespace cra {
namespace {

struct EngineContinuation {
  CraRunWindowsEngineFn run;
  // Borrowed across the synchronous C entry call, with no ownership transfer.
  RAW_PTR_EXCLUSION void* context;
  int invalid_launch;
  const DWORD owner_thread = ::GetCurrentThreadId();
  bool entered = false;
};

int __cdecl EnterEngine(void* context) {
  auto* engine = static_cast<EngineContinuation*>(context);
  if (engine->owner_thread != ::GetCurrentThreadId() || engine->entered) {
    return engine->invalid_launch;
  }
  engine->entered = true;
  return engine->run(engine->context);
}

}  // namespace

int RunHostedWindowsBrowser(void* chrome_module,
                            const wchar_t* app_path,
                            void (*before_entry)(),
                            CraRunWindowsEngineFn engine,
                            void* engine_context,
                            WindowsBrowserLaunchErrors errors) {
  using ValidateFn = int(__cdecl*)();
  const auto validate = reinterpret_cast<ValidateFn>(::GetProcAddress(
      static_cast<HMODULE>(chrome_module), "CraValidateEngineLaunch"));
  if (!validate || validate() != 1) {
    return errors.invalid_launch;
  }

  // Swift and its app-local dependencies are loaded from the executable's
  // directory. Do not search the process's current working directory or PATH.
  const HMODULE app = ::LoadLibraryExW(
      app_path, nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!app) {
    return errors.missing_data;
  }
  const auto start = reinterpret_cast<CraStartWindowsBrowserFn>(
      ::GetProcAddress(app, "CraStartWindowsBrowser"));
  if (!start) {
    ::FreeLibrary(app);
    return errors.missing_data;
  }

  before_entry();
  EngineContinuation continuation{engine, engine_context, errors.invalid_launch};
  const CraWindowsBrowserStartup startup{sizeof(CraWindowsBrowserStartup),
                                        chrome_module, ::GetCommandLineW(),
                                        &EnterEngine, &continuation,
                                        errors.process_notified};
  // Keep the Swift runtime and its code resident through process teardown.
  return start(&startup);
}

}  // namespace cra
