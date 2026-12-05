#ifndef CRA_WINDOWS_HOSTED_PAGE_ZOOM_WIN_H_
#define CRA_WINDOWS_HOSTED_PAGE_ZOOM_WIN_H_

struct CraWindowsPage;
namespace content {
class WebContents;
}

namespace cra {

void SuppressHostedZoomBubble(content::WebContents& contents);

}  // namespace cra

extern "C" {
__declspec(dllexport) double __cdecl CraHostedPageZoomLevel(CraWindowsPage* page);
__declspec(dllexport) void __cdecl CraSetHostedPageZoomLevel(CraWindowsPage* page,
                                                           double level);
__declspec(dllexport) int __cdecl CraHostedChromeZoomBubbleShowing(CraWindowsPage* page);
__declspec(dllexport) int __cdecl CraSetHostedPageScale(CraWindowsPage* page,
                                                     double scale);
}

#endif  // CRA_WINDOWS_HOSTED_PAGE_ZOOM_WIN_H_
