#include "cra/windows/engine_startup_win.h"

#include <windows.h>

#include <array>
#include <utility>

#include "base/check.h"
#include "base/check_op.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/synchronization/lock.h"
#include "base/task/current_thread.h"
#include "base/win/object_watcher.h"
#include "base/win/scoped_handle.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/chrome_elf/chrome_elf_main.h"
#include "chrome/common/chrome_paths_internal.h"
#include "chrome/common/chrome_switches.h"
#include "chrome/install_static/install_util.h"
#include "cra/engine_lifecycle.h"

namespace {

struct Lifecycle {
  Lifecycle();
  ~Lifecycle();

  base::Lock lock;
  bool sealed = false;
  base::OnceClosure ready;
  base::OnceClosure shutdown;
  base::win::ScopedHandle main_queue_event;
  CraEngineDispatchCallback drain_main_queue = nullptr;
  DWORD owner_thread = 0;
};

Lifecycle::Lifecycle() = default;
Lifecycle::~Lifecycle() = default;

Lifecycle& GetLifecycle() {
  static base::NoDestructor<Lifecycle> lifecycle;
  return *lifecycle;
}

class WindowsEngineLifecycleParts final
    : public cra::EngineLifecycleParts,
      private base::win::ObjectWatcher::Delegate {
 public:
  WindowsEngineLifecycleParts(base::OnceClosure ready,
                              base::OnceClosure shutdown,
                              base::win::ScopedHandle main_queue_event,
                              CraEngineDispatchCallback drain_main_queue,
                              DWORD owner_thread);
  ~WindowsEngineLifecycleParts() override;

  void PostBrowserStart() override;
  void PostMainMessageLoopRun() override;

 private:
  void OnObjectSignaled(HANDLE object) override;
  void WatchMainQueue();

  // Destroy the watcher before releasing its duplicate of the dispatch event.
  base::win::ScopedHandle main_queue_event_;
  const CraEngineDispatchCallback drain_main_queue_;
  const DWORD owner_thread_;
  base::win::ObjectWatcher watcher_;
};

WindowsEngineLifecycleParts::WindowsEngineLifecycleParts(
    base::OnceClosure ready,
    base::OnceClosure shutdown,
    base::win::ScopedHandle main_queue_event,
    CraEngineDispatchCallback drain_main_queue,
    DWORD owner_thread)
    : EngineLifecycleParts(std::move(ready), std::move(shutdown)),
      main_queue_event_(std::move(main_queue_event)),
      drain_main_queue_(drain_main_queue),
      owner_thread_(owner_thread) {}

WindowsEngineLifecycleParts::~WindowsEngineLifecycleParts() = default;

void WindowsEngineLifecycleParts::PostBrowserStart() {
  if (main_queue_event_.is_valid()) {
    WatchMainQueue();
  }
  EngineLifecycleParts::PostBrowserStart();
}

void WindowsEngineLifecycleParts::PostMainMessageLoopRun() {
  watcher_.StopWatching();
  main_queue_event_.Close();
  EngineLifecycleParts::PostMainMessageLoopRun();
}

void WindowsEngineLifecycleParts::OnObjectSignaled(HANDLE object) {
  CHECK_EQ(object, main_queue_event_.get());
  CHECK_EQ(::GetCurrentThreadId(), owner_thread_);
  drain_main_queue_(nullptr);
  // The Swift event is auto-reset. A signal arriving during the drain remains
  // pending until this next wait, without posting nested drains or polling.
  WatchMainQueue();
}

void WindowsEngineLifecycleParts::WatchMainQueue() {
  CHECK(base::CurrentUIThread::IsSet());
  CHECK_EQ(::GetCurrentThreadId(), owner_thread_);
  CHECK(watcher_.StartWatchingOnce(main_queue_event_.get(), this));
}

std::unique_ptr<ChromeBrowserMainExtraParts> MakeWindowsParts() {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  return std::make_unique<WindowsEngineLifecycleParts>(
      std::move(lifecycle.ready), std::move(lifecycle.shutdown),
      std::move(lifecycle.main_queue_event), lifecycle.drain_main_queue,
      lifecycle.owner_thread);
}

int RegisterLifecycle(void* context,
                      CraEngineLifecycleCallback ready,
                      CraEngineLifecycleCallback shutdown,
                      base::win::ScopedHandle main_queue_event,
                      CraEngineDispatchCallback drain_main_queue) {
  if (!ready || !shutdown) {
    return 0;
  }

  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (lifecycle.ready || lifecycle.sealed) {
    return 0;
  }
  lifecycle.ready = base::BindOnce(ready, context);
  lifecycle.shutdown = base::BindOnce(shutdown, context);
  lifecycle.main_queue_event = std::move(main_queue_event);
  lifecycle.drain_main_queue = drain_main_queue;
  lifecycle.owner_thread = ::GetCurrentThreadId();
  return 1;
}

// Canonicalize the closest existing ancestor when the stock directory has
// not been created yet. This also resolves junctions above a missing path.
base::FilePath CanonicalStockDirectory(const base::FilePath& path) {
  base::FilePath canonical;
  if (base::NormalizeFilePath(path, &canonical)) {
    return canonical;
  }
  const auto parent = path.DirName();
  if (parent == path || base::PathExists(path)) {
    return {};
  }
  canonical = CanonicalStockDirectory(parent);
  return canonical.empty() ? canonical : canonical.Append(path.BaseName());
}

bool ValidateProfile(const base::FilePath& requested) {
  base::FilePath selected;
  base::FilePath stock;
  if (!requested.IsAbsolute() || !base::DirectoryExists(requested) ||
      !base::NormalizeFilePath(requested, &selected) ||
      !base::FilePath::CompareEqualIgnoreCase(requested.value(),
                                             selected.value()) ||
      !chrome::GetDefaultUserDataDirectory(&stock)) {
    return false;
  }
  stock = CanonicalStockDirectory(stock);
  if (stock.empty() || stock.IsParent(selected) || selected.IsParent(stock) ||
      base::FilePath::CompareEqualIgnoreCase(stock.value(), selected.value())) {
    return false;
  }

  // ChromeMainDelegate, Crashpad and the singleton use chrome_elf's profile
  // resolution. Require it to agree with the native command line without a
  // policy redirect or substitution.
  std::array<wchar_t, MAX_PATH> resolved{}, invalid{};
  bool policy_set = false;
  return GetUserDataDirectoryThunk(resolved.data(), resolved.size(),
                                   invalid.data(), invalid.size(),
                                   &policy_set) &&
         !policy_set && !invalid[0] &&
         base::FilePath::CompareEqualIgnoreCase(resolved.data(),
                                               selected.value());
}

}  // namespace

extern "C" __declspec(dllexport) int __cdecl CraConfigureEngineLifecycle(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown) {
  return RegisterLifecycle(context, ready, shutdown, base::win::ScopedHandle(),
                           nullptr);
}

extern "C" __declspec(dllexport) int __cdecl
CraConfigureEngineLifecycleWithDispatch(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown,
    void* main_queue_event,
    CraEngineDispatchCallback drain_main_queue) {
  if (!main_queue_event || main_queue_event == INVALID_HANDLE_VALUE ||
      !drain_main_queue) {
    return 0;
  }
  HANDLE duplicate = nullptr;
  const HANDLE process = ::GetCurrentProcess();
  if (!::DuplicateHandle(process, main_queue_event, process, &duplicate,
                         SYNCHRONIZE, FALSE, 0)) {
    return 0;
  }
  return RegisterLifecycle(context, ready, shutdown,
                           base::win::ScopedHandle(duplicate),
                           drain_main_queue);
}

namespace cra {

bool PrepareWindowsEngineStartup(base::CommandLine& command_line,
                                 bool has_sandbox_broker) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (lifecycle.sealed) {
    return false;
  }
  lifecycle.sealed = true;

  const auto marker = install_static::GetCommandLineSwitch(
      ::GetCommandLineW(), install_static::kCraHostedBrowserSwitch);
  if (!marker && !lifecycle.ready) {
    return true;
  }
  if (!marker || !marker->empty() || !lifecycle.ready || !has_sandbox_broker ||
      (lifecycle.main_queue_event.is_valid() &&
       lifecycle.owner_thread != ::GetCurrentThreadId()) ||
      command_line.GetSwitches().size() != 2 || !command_line.GetArgs().empty() ||
      !command_line.HasSwitch(switches::kUserDataDir) ||
      !ValidateProfile(command_line.GetSwitchValuePath(switches::kUserDataDir))) {
    return false;
  }

  command_line.AppendSwitch(switches::kNoFirstRun);
  command_line.AppendSwitch(switches::kNoDefaultBrowserCheck);
  command_line.AppendSwitch(switches::kNoStartupWindow);
  command_line.AppendSwitchASCII(switches::kProfileDirectory, "Default");
  g_extra_parts_factory = &MakeWindowsParts;
  return true;
}

}  // namespace cra
