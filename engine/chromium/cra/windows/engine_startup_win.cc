#include "cra/windows/engine_startup_win.h"

#include <utility>

#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/synchronization/lock.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "cra/engine_lifecycle.h"

namespace {

struct Lifecycle {
  Lifecycle();
  ~Lifecycle();

  base::Lock lock;
  bool sealed = false;
  base::OnceClosure ready;
  base::OnceClosure shutdown;
};

Lifecycle::Lifecycle() = default;
Lifecycle::~Lifecycle() = default;

Lifecycle& GetLifecycle() {
  static base::NoDestructor<Lifecycle> lifecycle;
  return *lifecycle;
}

std::unique_ptr<ChromeBrowserMainExtraParts> MakeWindowsParts() {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  return std::make_unique<cra::EngineLifecycleParts>(
      std::move(lifecycle.ready), std::move(lifecycle.shutdown));
}

}  // namespace

extern "C" __declspec(dllexport) int __cdecl CraConfigureEngineLifecycle(
    void* context,
    CraEngineLifecycleCallback ready,
    CraEngineLifecycleCallback shutdown) {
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
  return 1;
}

namespace cra {

void SealWindowsEngineLifecycle() {
  auto& lifecycle = GetLifecycle();
  base::AutoLock lock(lifecycle.lock);
  lifecycle.sealed = true;
  if (lifecycle.ready) {
    g_extra_parts_factory = &MakeWindowsParts;
  }
}

}  // namespace cra
