#ifndef CRA_PAGE_HISTORY_H_
#define CRA_PAGE_HISTORY_H_

#include <string>

#include "base/values.h"

class GURL;

namespace content {
class WebContents;
}

namespace cra {

// Cra.getHistory's original Chromium session pickle, current index and address.
base::DictValue GetPageHistory(content::WebContents* contents);

// Restores the original session format before the page navigates. Checks the
// decoded current entry when expected_url is supplied by the host.
int RestorePageHistory(content::WebContents* contents,
                       const std::string& history,
                       int index,
                       std::string* error,
                       const GURL* expected_url = nullptr);

}  // namespace cra

#endif  // CRA_PAGE_HISTORY_H_
