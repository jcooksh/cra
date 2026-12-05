#ifndef CONTENT_PUBLIC_BROWSER_CRA_WINDOWLESS_PAGE_H_
#define CONTENT_PUBLIC_BROWSER_CRA_WINDOWLESS_PAGE_H_

#include "content/public/browser/web_contents.h"

namespace content {

inline constexpr char kCraWindowlessPage = 0;

inline bool IsCraWindowlessPage(const WebContents* contents) {
  return contents && contents->GetUserData(&kCraWindowlessPage);
}

}  // namespace content

#endif  // CONTENT_PUBLIC_BROWSER_CRA_WINDOWLESS_PAGE_H_
