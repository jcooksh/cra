#include "cra/windows/hosted_page_zoom_win.h"

#include <cmath>
#include <limits>

#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/views/location_bar/zoom_bubble_coordinator.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "cra/windows/hosted_web_contents.h"

namespace {

content::WebContents* LivePage(CraWindowsPage* page) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  return contents && !contents->IsBeingDestroyed() ? contents : nullptr;
}

}  // namespace

void cra::SuppressHostedZoomBubble(content::WebContents& contents) {
  if (auto* controller = zoom::ZoomController::FromWebContents(&contents)) {
    // Cra's existing View actions show a zoom toast in its own window.
    controller->SetShowsNotificationBubble(false);
  }
}

double __cdecl CraHostedPageZoomLevel(CraWindowsPage* page) {
  auto* contents = LivePage(page);
  auto* controller =
      contents ? zoom::ZoomController::FromWebContents(contents) : nullptr;
  return controller ? controller->GetZoomLevel() : 0;
}

void __cdecl CraSetHostedPageZoomLevel(CraWindowsPage* page, double level) {
  auto* contents = LivePage(page);
  auto* controller =
      contents ? zoom::ZoomController::FromWebContents(contents) : nullptr;
  if (controller && std::isfinite(level)) {
    // An adopted page can acquire its zoom controller after observation starts.
    controller->SetShowsNotificationBubble(false);
    controller->SetZoomLevel(level);
  }
}

int __cdecl CraHostedChromeZoomBubbleShowing(CraWindowsPage* page) {
  auto* contents = LivePage(page);
  auto* browser = contents ? GlobalBrowserCollection::GetInstance()
                                 ->FindBrowserWithTab(contents)
                           : nullptr;
  auto* bubble = browser ? ZoomBubbleCoordinator::From(browser) : nullptr;
  return bubble && bubble->IsShowing();
}

int __cdecl CraSetHostedPageScale(CraWindowsPage* page, double scale) {
  auto* contents = LivePage(page);
  auto* frame = contents ? contents->GetPrimaryMainFrame() : nullptr;
  if (!frame || !frame->IsActive() || !frame->IsRenderFrameLive() ||
      !std::isfinite(scale) || scale <= 0 ||
      scale > std::numeric_limits<float>::max()) {
    return 0;
  }
  const float factor = static_cast<float>(scale);
  if (factor <= 0) {
    return 0;
  }
  contents->SetPageScale(factor);
  return 1;
}
