#ifndef CRA_ENGINE_LIFECYCLE_H_
#define CRA_ENGINE_LIFECYCLE_H_

#include "base/functional/callback.h"
#include "chrome/browser/chrome_browser_main_extra_parts.h"

namespace cra {

class EngineLifecycleParts : public ChromeBrowserMainExtraParts {
 public:
  EngineLifecycleParts(base::OnceClosure ready, base::OnceClosure shutdown);
  ~EngineLifecycleParts() override;

  void PostBrowserStart() override;
  void PostMainMessageLoopRun() override;

 private:
  base::OnceClosure ready_;
  base::OnceClosure shutdown_;
};

}  // namespace cra

#endif  // CRA_ENGINE_LIFECYCLE_H_
