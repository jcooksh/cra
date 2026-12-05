#include "cra/windows/hosted_page_print_win.h"

#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "cra/page_print.h"
#include "cra/windows/hosted_web_contents.h"

int __cdecl CraPrintHostedPage(CraWindowsPage* page) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() ||
      contents->GetVisibility() != content::Visibility::VISIBLE) {
    return 0;
  }
  auto* frame = contents->GetPrimaryMainFrame();
  return frame && frame->IsActive() && frame->IsRenderFrameLive() &&
         cra::PrintPage(contents);
}
