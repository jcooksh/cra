#ifndef CRA_PAGE_FIND_H_
#define CRA_PAGE_FIND_H_

#include <string>

#include "base/uuid.h"
#include "components/find_in_page/find_tab_helper.h"
#include "components/find_in_page/find_types.h"

namespace cra {

// Chrome owns text matching and next/previous navigation. The original Swift
// Find and Ask on Page controllers distinguish their replies by UUID and purpose.
class PageFindSession {
 public:
  void Start(find_in_page::FindTabHelper& helper,
             const std::u16string& text,
             bool forward,
             bool match_case,
             const base::Uuid& generation,
             bool quote) {
    if (!generation.is_valid()) {
      return;
    }
    if (generation_ != generation || quote_ != quote) {
      Stop(&helper, false);
      generation_ = generation;
      quote_ = quote;
    }
    helper.StartFinding(text, forward, match_case, /*find_match=*/true);
  }

  void Stop(find_in_page::FindTabHelper* helper, bool clear_selection) {
    // StopFinding may synchronously publish the previous result.
    generation_ = base::Uuid();
    if (helper) {
      helper->StopFinding(clear_selection ? find_in_page::SelectionAction::kClear
                                          : find_in_page::SelectionAction::kKeep);
    }
  }

  const base::Uuid& generation() const { return generation_; }
  bool quote() const { return quote_; }

 private:
  base::Uuid generation_;
  bool quote_ = false;
};

}  // namespace cra

#endif  // CRA_PAGE_FIND_H_
