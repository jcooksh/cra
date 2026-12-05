#ifndef CRA_PAGE_PRINT_H_
#define CRA_PAGE_PRINT_H_

#include "chrome/browser/printing/print_view_manager_common.h"

namespace cra {

inline bool PrintPage(content::WebContents* contents) {
  // Cra owns the visible window. Chromium's preview would use the hidden
  // BrowserView; its system dialog prints the selected WebContents directly.
  return contents &&
         printing::StartPrint(contents, /*print_preview_disabled=*/true,
                              /*has_selection=*/false);
}

}  // namespace cra

#endif  // CRA_PAGE_PRINT_H_
