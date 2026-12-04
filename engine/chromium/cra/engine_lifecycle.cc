#include "cra/engine_lifecycle.h"

#include <utility>

namespace cra {

EngineLifecycleParts::EngineLifecycleParts(base::OnceClosure ready,
                                           base::OnceClosure shutdown)
    : ready_(std::move(ready)), shutdown_(std::move(shutdown)) {}

EngineLifecycleParts::~EngineLifecycleParts() = default;

void EngineLifecycleParts::PostBrowserStart() {
  if (ready_) {
    std::move(ready_).Run();
  }
}

void EngineLifecycleParts::PostMainMessageLoopRun() {
  if (shutdown_) {
    std::move(shutdown_).Run();
  }
}

}  // namespace cra
