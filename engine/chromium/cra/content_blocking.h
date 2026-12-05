#ifndef CRA_CONTENT_BLOCKING_H_
#define CRA_CONTENT_BLOCKING_H_

#include <string>

#include "content/public/browser/render_frame_host.h"
#include "cra/CraContentBlocker.h"
#include "url/origin.h"

namespace cra {
// Cra's ad and tracker blocking (patches/cra-content-blocking.patch): a request third-party to its top-level
// page, to a listed domain. The page is the asking frame's; a frame's navigation has none, and then it is the
// navigation's top frame (up to engine -10 such frames were never blocked).
inline bool BlockRequest(const GURL& url, const content::GlobalRenderFrameHostId& frame, const url::Origin* top_frame) {
  if (!cra_blocker::Enabled().load(std::memory_order_relaxed)) {
    return false;
  }
  std::string page;
  if (content::RenderFrameHost* host = content::RenderFrameHost::FromID(frame)) {
    page = cra_blocker::WebHost(host->GetOutermostMainFrame()->GetLastCommittedURL().spec());
  } else if (top_frame && !top_frame->opaque()) {
    page = cra_blocker::WebHost(top_frame->GetURL().spec());
  } else {
    return false;
  }
  return cra_blocker::ShouldBlock(cra_blocker::WebHost(url.spec()), page);
}

}  // namespace cra
#endif  // CRA_CONTENT_BLOCKING_H_
