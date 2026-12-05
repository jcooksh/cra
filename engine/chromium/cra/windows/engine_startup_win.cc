#include "cra/windows/hosted_web_contents.h"
#include "cra/windows/page_viewport_win.h"
#include "cra/windows/engine_startup_win.h"

#include <windows.h>

#include <array>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "base/base_paths.h"
#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/check.h"
#include "base/check_op.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/path_service.h"
#include "base/scoped_add_feature_flags.h"
#include "base/strings/string_split.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/synchronization/lock.h"
#include "base/task/current_thread.h"
#include "base/task/single_thread_task_runner.h"
#include "base/win/object_watcher.h"
#include "base/win/scoped_handle.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/browser/lifetime/application_lifetime_desktop.h"
#include "chrome/browser/win/cra_hosted_relaunch.h"
#include "chrome/chrome_elf/chrome_elf_main.h"
#include "chrome/common/chrome_constants.h"
#include "chrome/common/chrome_switches.h"
#include "chrome/install_static/install_details.h"
#include "chrome/install_static/install_util.h"
#include "chrome/install_static/user_data_dir.h"
#include "components/keep_alive_registry/keep_alive_types.h"
#include "components/keep_alive_registry/scoped_keep_alive.h"
#include "content/public/common/content_switches.h"
#include "cra/engine_lifecycle.h"
#include "cra/content_blocking.h"
#include "extensions/common/extension_features.h"
#include "cra/windows/extension_startup_win.h"
#include "cra/windows/profile_lock_win.h"
#include "ui/base/ui_base_switches.h"
#include "url/gurl.h"

// chrome_elf owns the primary install details. Read its payload before
// ChromeMain sets up this DLL's own secondary copy.
extern "C" const install_static::InstallDetails::Payload __declspec(dllimport)*
GetInstallDetailsPayload();

namespace {

struct HostedStartup {
  base::FilePath profile;
  base::FilePath log_file;
  std::wstring locale;
};

struct HostedExtension {
  base::FilePath path;
  cra::HostedExtensionScope scope;
};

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
  std::optional<HostedStartup> startup;
  std::unique_ptr<ScopedKeepAlive> keep_alive;
  std::vector<HostedExtension> extensions;
  base::FilePath extension_profile_root;
  base::FilePath relaunch_profile;
  std::vector<std::string> relaunch_urls;
  base::RepeatingCallback<void(const std::string&)> relaunch_received;
  bool quit_active = false;
  bool quit_pending = false;
  base::RepeatingClosure quit_cancelled;
  base::RepeatingClosure quit_accepted;
};

Lifecycle::Lifecycle() = default;
Lifecycle::~Lifecycle() = default;

Lifecycle& GetLifecycle() {
  static base::NoDestructor<Lifecycle> lifecycle;
  return *lifecycle;
}

constexpr size_t kMaxRelaunchBytes = 256 * 1024;
constexpr size_t kMaxRelaunchURLs = 256;

bool ValidRelaunchProjection(std::string_view input,
                             size_t count,
                             size_t total_size) {
  return input.size() < kMaxRelaunchBytes - total_size &&
         count < kMaxRelaunchURLs &&
         input.find_first_of("\\\r\n\t ") == std::string_view::npos &&
         input.find('\0') == std::string_view::npos && base::IsStringUTF8(input) &&
         (base::StartsWith(input, "http://", base::CompareCase::INSENSITIVE_ASCII) ||
          base::StartsWith(input, "https://",
                           base::CompareCase::INSENSITIVE_ASCII));
}

bool AddCanonicalRelaunchURL(std::string_view input,
                             std::vector<std::string>& urls,
                             size_t& total_size) {
  if (!ValidRelaunchProjection(input, urls.size(), total_size)) {
    return false;
  }
  const GURL url(input);
  if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || !url.has_host() ||
      url.spec().size() >= kMaxRelaunchBytes - total_size) {
    return false;
  }
  total_size += url.spec().size() + 1;
  urls.push_back(url.spec());
  return true;
}

void FormatHostedRelaunch(base::CommandLine& notification) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (lifecycle.relaunch_profile.empty() ||
      lifecycle.owner_thread != ::GetCurrentThreadId()) {
    return;
  }

  // Chromium's own startup switches (including logging and language) must not
  // be forwarded as commands. Send only the accepted profile and web links.
  base::CommandLine hosted(notification.GetProgram());
  hosted.AppendSwitch("cra-hosted-browser");
  hosted.AppendSwitchPath(switches::kUserDataDir, lifecycle.relaunch_profile);
  // Chromium has registered its URL schemes and initialized ICU by the time
  // the hosted ProcessSingleton attempts to notify an existing browser.
  std::vector<std::string> urls;
  size_t total_size = 0;
  for (const auto& url : lifecycle.relaunch_urls) {
    if (!AddCanonicalRelaunchURL(url, urls, total_size)) {
      notification = std::move(hosted);
      return;
    }
  }
  for (const auto& url : urls) {
    hosted.AppendArg(url);
  }
  notification = std::move(hosted);
}

void ReceiveHostedRelaunch(const base::CommandLine& notification) {
  const auto& switches_map = notification.GetSwitches();
  for (const auto& [name, value] : switches_map) {
    if (name != "cra-hosted-browser" && name != switches::kUserDataDir &&
        name != switches::kSourceShortcut && name != switches::kSourceAppId) {
      return;
    }
  }
  if (!notification.HasSwitch("cra-hosted-browser") ||
      !notification.GetSwitchValueNative("cra-hosted-browser").empty()) {
    return;
  }

  auto& lifecycle = GetLifecycle();
  base::RepeatingCallback<void(const std::string&)> callback;
  {
    base::AutoLock lock(lifecycle.lock);
    if (!lifecycle.relaunch_received || lifecycle.relaunch_profile.empty() ||
        lifecycle.owner_thread != ::GetCurrentThreadId() ||
        !base::FilePath::CompareEqualIgnoreCase(
            lifecycle.relaunch_profile.value(),
            notification.GetSwitchValuePath(switches::kUserDataDir).value())) {
      return;
    }
    callback = lifecycle.relaunch_received;
  }

  std::vector<std::string> urls;
  size_t total_size = 0;
  for (const auto& arg : notification.GetArgs()) {
    if (!AddCanonicalRelaunchURL(base::WideToUTF8(arg), urls, total_size)) {
      return;
    }
  }
  callback.Run(base::JoinString(urls, "\n"));
}

std::unique_ptr<ScopedKeepAlive> KeepHostedBrowserAlive() {
  return std::make_unique<ScopedKeepAlive>(KeepAliveOrigin::APP_CONTROLLER,
                                           KeepAliveRestartOption::DISABLED);
}

void ResolveHostedQuit(bool browser_exited) {
  auto& lifecycle = GetLifecycle();
  base::RepeatingClosure callback;
  std::unique_ptr<ScopedKeepAlive> released;
  {
    base::AutoLock lock(lifecycle.lock);
    if (browser_exited) {
      lifecycle.quit_active = false;
      released = std::move(lifecycle.keep_alive);
    }
    if (lifecycle.quit_pending) {
      lifecycle.quit_pending = false;
      callback = browser_exited ? lifecycle.quit_accepted
                                : lifecycle.quit_cancelled;
    }
    if (browser_exited) {
      lifecycle.quit_cancelled.Reset();
      lifecycle.quit_accepted.Reset();
    }
  }
  released.reset();
  if (callback && !browser_exited) {
    auto keep_alive = KeepHostedBrowserAlive();
    base::AutoLock lock(lifecycle.lock);
    if (lifecycle.quit_active && !lifecycle.quit_pending && !lifecycle.keep_alive) {
      lifecycle.keep_alive = std::move(keep_alive);
    }
  }
  if (callback) {
    callback.Run();
  }
}

void BeginHostedQuit() {
  std::unique_ptr<ScopedKeepAlive> keep_alive;
  {
    auto& lifecycle = GetLifecycle();
    base::AutoLock lock(lifecycle.lock);
    if (!lifecycle.quit_active || !lifecycle.quit_pending) {
      return;
    }
    keep_alive = std::move(lifecycle.keep_alive);
  }
  keep_alive.reset();
  chrome::CloseAllBrowsersAndQuit();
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
  base::CallbackListSubscription quit_cancelled_subscription_;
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
  quit_cancelled_subscription_ = chrome::AddBrowserCloseCancelledCallback(
      base::BindRepeating(&ResolveHostedQuit, false));
  auto keep_alive = KeepHostedBrowserAlive();
  {
    auto& lifecycle = GetLifecycle();
    base::AutoLock lock(lifecycle.lock);
    lifecycle.quit_active = true;
    lifecycle.keep_alive = std::move(keep_alive);
  }
  EngineLifecycleParts::PostBrowserStart();
}

void WindowsEngineLifecycleParts::PostMainMessageLoopRun() {
  watcher_.StopWatching();
  main_queue_event_.Close();
  quit_cancelled_subscription_ = {};
  ResolveHostedQuit(true);
  {
    auto& lifecycle = GetLifecycle();
    base::AutoLock lock(lifecycle.lock);
    // Keep the receiver hook installed so late notifications cannot fall
    // through to Chrome's normal startup-window command processing.
    lifecycle.relaunch_received.Reset();
    lifecycle.relaunch_urls.clear();
  }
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

bool ValidateHostedProfile(const base::CommandLine& command_line,
                           const std::wstring& native_command_line,
                           const std::optional<std::wstring>& marker,
                           const install_static::InstallConstants& mode) {
  if (!marker || !marker->empty() || command_line.GetSwitches().size() != 2 ||
      !command_line.GetArgs().empty() ||
      !command_line.HasSwitch(switches::kUserDataDir)) {
    return false;
  }
  const auto requested = command_line.GetSwitchValuePath(switches::kUserDataDir);
  base::FilePath selected;
  base::FilePath stock;
  if (!requested.IsAbsolute() || !base::DirectoryExists(requested) ||
      !base::NormalizeFilePath(requested, &selected) ||
      selected.value().size() >= MAX_PATH ||
      !base::FilePath::CompareEqualIgnoreCase(requested.value(),
                                             selected.value()) ||
      !base::PathService::Get(base::DIR_LOCAL_APP_DATA, &stock)) {
    return false;
  }
  std::wstring install_subdirectory;
  install_static::AppendChromeInstallSubDirectory(mode, true,
                                                  &install_subdirectory);
  stock = CanonicalStockDirectory(
      stock.Append(install_subdirectory).Append(chrome::kUserDataDirname));
  if (stock.empty() || stock.IsParent(selected) || selected.IsParent(stock) ||
      base::FilePath::CompareEqualIgnoreCase(stock.value(), selected.value())) {
    return false;
  }

  // The hosted branch checks policy and the existing directory without any
  // fallback. Evaluate it uncached so preflight doesn't fix the profile in
  // chrome_elf, and ChromeMain can independently check it again.
  std::wstring resolved, invalid;
  bool policy_set = false;
  return install_static::GetUserDataDirectoryImpl(
             native_command_line, mode, &resolved, &invalid, &policy_set) &&
         !policy_set && invalid.empty() &&
         base::FilePath::CompareEqualIgnoreCase(resolved, selected.value());
}

bool MatchesElfProfile(const base::FilePath& requested) {
  // ChromeMainDelegate, Crashpad and the singleton use this resolution.
  std::array<wchar_t, MAX_PATH> resolved{}, invalid{};
  bool policy_set = false;
  return GetUserDataDirectoryThunk(resolved.data(), resolved.size(),
                                   invalid.data(), invalid.size(),
                                   &policy_set) &&
         !policy_set && !invalid[0] &&
         base::FilePath::CompareEqualIgnoreCase(resolved.data(),
                                               requested.value());
}

}  // namespace

extern "C" __declspec(dllexport) int __cdecl CraValidateEngineLaunch() {
  const auto* details = GetInstallDetailsPayload();
  if (!details || details->size != sizeof(*details) || !details->mode) {
    return 0;
  }
  const std::wstring native_command_line = ::GetCommandLineW();
  const auto marker = install_static::GetCommandLineSwitch(
      native_command_line, install_static::kCraHostedBrowserSwitch);
  return ValidateHostedProfile(base::CommandLine::FromString(native_command_line),
                               native_command_line, marker, *details->mode);
}

namespace {

base::FilePath MatchingHostedProfile(const wchar_t* cache_path) {
  if (!cache_path || !CraValidateEngineLaunch()) {
    return {};
  }
  // Swift's file URL and Win32 may spell separators differently. The actual
  // directory must resolve to the exact existing profile accepted by Chrome.
  const auto expected_profile =
      base::FilePath(cache_path).NormalizePathSeparators();
  const auto native_profile = base::CommandLine::FromString(::GetCommandLineW())
                                  .GetSwitchValuePath(switches::kUserDataDir);
  base::FilePath resolved;
  if (!expected_profile.IsAbsolute() ||
      !base::NormalizeFilePath(expected_profile, &resolved) ||
      !base::FilePath::CompareEqualIgnoreCase(resolved.value(),
                                             native_profile.value())) {
    return {};
  }
  return resolved;
}

std::vector<base::FilePath> ExtensionsForHostedProfile(
    const base::FilePath& profile) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (lifecycle.extension_profile_root.value() != profile.DirName().value()) {
    return {};
  }
  const auto profile_name = profile.BaseName();
  std::vector<base::FilePath> paths;
  for (const auto& extension : lifecycle.extensions) {
    if (cra::HostedExtensionAllowsProfile(extension.scope, profile_name.value())) {
      paths.push_back(extension.path);
    }
  }
  return paths;
}

bool MayPrepareHostedProfile(const Lifecycle& lifecycle) {
  return !lifecycle.sealed && lifecycle.ready &&
         lifecycle.owner_thread == ::GetCurrentThreadId();
}

}  // namespace

extern "C" __declspec(dllexport) void* __cdecl
CraAcquireHostedProfileMaintenance(const wchar_t* cache_path) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!MayPrepareHostedProfile(lifecycle)) {
    return nullptr;
  }
  const auto profile = MatchingHostedProfile(cache_path);
  if (profile.empty()) {
    return nullptr;
  }
  return cra::AcquireProfileMaintenanceLock(
      profile.AppendASCII("lockfile").value().c_str());
}

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedStartup(
    const wchar_t* cache_path,
    const wchar_t* log_path,
    const wchar_t* locale) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!MayPrepareHostedProfile(lifecycle) || lifecycle.startup) {
    return 0;
  }
  auto resolved = MatchingHostedProfile(cache_path);
  if (resolved.empty()) {
    return 0;
  }

  auto log_file = log_path ? base::FilePath(log_path).NormalizePathSeparators()
                           : base::FilePath();
  if (!log_file.empty() &&
      (!log_file.IsAbsolute() || log_file.ReferencesParent() ||
       base::DirectoryExists(log_file))) {
    return 0;
  }
  lifecycle.startup = HostedStartup{std::move(resolved), std::move(log_file),
                                    locale ? locale : L""};
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedExtensions(
    const CraHostedExtensionSpec* entries,
    size_t count) {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!MayPrepareHostedProfile(lifecycle)) {
    return 0;
  }
  lifecycle.extensions.clear();
  if (count == 0) {
    return 1;
  }
  if (!entries) {
    return 0;
  }

  std::vector<HostedExtension> extensions;
  // SAFETY: The Swift caller lends `count` contiguous input records until
  // this call returns. Both strings in each record are borrowed C strings.
  for (const auto& entry : UNSAFE_BUFFERS(base::span(entries, count))) {
    if (!entry.path || !entry.scope) {
      return 0;
    }
    const auto requested = base::FilePath(entry.path).NormalizePathSeparators();
    auto scope = cra::ParseHostedExtensionScope(entry.scope);
    base::FilePath canonical;
    if (!scope || !requested.IsAbsolute() || requested.ReferencesParent() ||
        !base::NormalizeFilePath(requested, &canonical) ||
        !base::DirectoryExists(canonical)) {
      return 0;
    }
    const auto manifest = canonical.AppendASCII("manifest.json");
    if (!base::PathExists(manifest) || base::DirectoryExists(manifest)) {
      return 0;
    }
    for (const auto& extension : extensions) {
      if (base::FilePath::CompareEqualIgnoreCase(extension.path.value(),
                                               canonical.value())) {
        return 0;
      }
    }
    extensions.push_back({std::move(canonical), std::move(*scope)});
  }
  lifecycle.extensions = std::move(extensions);
  return 1;
}

extern "C" __declspec(dllexport) const char* __cdecl
CraHostedChromiumVersion() {
  return chrome::kChromeVersion;
}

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

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedRelaunch(
    void* context,
    CraHostedRelaunchCallback received,
    const char* projected_urls,
    size_t size) {
  if (!received || (!projected_urls && size) || size > kMaxRelaunchBytes) {
    return 0;
  }
  std::vector<std::string> urls;
  size_t total_size = 0;
  // The Swift entry registers links before ChromeMain. GURL would consume the
  // scheme registry before Chromium has registered its additional schemes.
  if (size) {
    for (auto url : base::SplitStringPiece(
             std::string_view(projected_urls, size), "\n",
             base::KEEP_WHITESPACE, base::SPLIT_WANT_ALL)) {
      if (!ValidRelaunchProjection(url, urls.size(), total_size)) {
        return 0;
      }
      total_size += url.size() + 1;
      urls.emplace_back(url);
    }
  }
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!MayPrepareHostedProfile(lifecycle) || lifecycle.relaunch_received) {
    return 0;
  }
  lifecycle.relaunch_urls = std::move(urls);
  lifecycle.relaunch_received = base::BindRepeating(
      [](CraHostedRelaunchCallback handler, void* context,
         const std::string& urls) { handler(context, urls.data(), urls.size()); },
      received, context);
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraConfigureHostedQuit(
    void* context,
    CraEngineLifecycleCallback cancelled,
    CraEngineLifecycleCallback accepted) {
  if (!cancelled || !accepted) {
    return 0;
  }
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!lifecycle.quit_active || lifecycle.quit_cancelled ||
      lifecycle.owner_thread != ::GetCurrentThreadId()) {
    return 0;
  }
  lifecycle.quit_cancelled = base::BindRepeating(cancelled, context);
  lifecycle.quit_accepted = base::BindRepeating(accepted, context);
  return 1;
}

extern "C" __declspec(dllexport) int __cdecl CraRequestHostedQuit() {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  if (!lifecycle.quit_active || lifecycle.quit_pending ||
      !lifecycle.quit_cancelled ||
      lifecycle.owner_thread != ::GetCurrentThreadId() ||
      !base::SingleThreadTaskRunner::HasCurrentDefault()) {
    return 0;
  }
  lifecycle.quit_pending = base::SingleThreadTaskRunner::GetCurrentDefault()
                               ->PostTask(FROM_HERE,
                                          base::BindOnce(&BeginHostedQuit));
  return lifecycle.quit_pending;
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

  const std::wstring native_command_line = ::GetCommandLineW();
  const auto marker = install_static::GetCommandLineSwitch(
      native_command_line, install_static::kCraHostedBrowserSwitch);
  if (!marker && !lifecycle.ready) {
    return true;
  }
  if (!lifecycle.ready || !has_sandbox_broker ||
      (lifecycle.main_queue_event.is_valid() &&
       lifecycle.owner_thread != ::GetCurrentThreadId()) ||
      !ValidateHostedProfile(command_line, native_command_line, marker,
                             install_static::InstallDetails::Get().mode()) ||
      !MatchesElfProfile(command_line.GetSwitchValuePath(switches::kUserDataDir))) {
    return false;
  }

  if (auto startup = std::move(lifecycle.startup)) {
    if (!base::FilePath::CompareEqualIgnoreCase(
            startup->profile.value(),
            command_line.GetSwitchValuePath(switches::kUserDataDir).value())) {
      return false;
    }
    if (!startup->locale.empty()) {
      command_line.AppendSwitchNative(switches::kLang, startup->locale);
    }
    if (!startup->log_file.empty()) {
      command_line.AppendSwitch(switches::kEnableLogging);
      command_line.AppendSwitchPath(switches::kLogFile, startup->log_file);
      command_line.AppendSwitchASCII(switches::kLoggingLevel, "1");
    }
  }
  // Match Cra's Mac startup. The fallback must see subresource requests even
  // before an extension has registered a network listener.
  base::ScopedAddFeatureFlags(&command_line).EnableIfNotSet(extensions_features::kForceWebRequestProxyForTest);
  command_line.AppendSwitch(switches::kNoFirstRun);
  command_line.AppendSwitch(switches::kNoDefaultBrowserCheck);
  command_line.AppendSwitch(switches::kNoStartupWindow);
  command_line.AppendSwitchASCII(switches::kProfileDirectory, "Default");
  if (!lifecycle.extensions.empty()) {
    lifecycle.extension_profile_root =
        command_line.GetSwitchValuePath(switches::kUserDataDir);
    g_hosted_extension_paths = &ExtensionsForHostedProfile;
  }
  if (lifecycle.relaunch_received) {
    lifecycle.relaunch_profile =
        command_line.GetSwitchValuePath(switches::kUserDataDir);
    g_format_hosted_relaunch = &FormatHostedRelaunch;
    g_receive_hosted_relaunch = &ReceiveHostedRelaunch;
  }
  InstallWindowsHostedFullscreenHooks();
  g_block_request = &cra::BlockRequest;
  InstallWindowsHostedPageMenuHooks();
  InstallWindowsHostedExclusiveAccessHook();
  g_extra_parts_factory = &MakeWindowsParts;
  return true;
}

}  // namespace cra
