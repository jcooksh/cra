#ifndef CRA_WINDOWS_HOSTED_TAB_ADOPTION_WIN_H_
#define CRA_WINDOWS_HOSTED_TAB_ADOPTION_WIN_H_

#include "cra/windows/hosted_web_contents.h"

class BrowserWindowInterface;
class Profile;
class GURL;
namespace content {
class WebContents;
}

namespace cra {

// Cra creates canonical hidden browsers itself. They are excluded from
// classifying new normal Chromium windows as stray extension windows.
BrowserWindowInterface* CreateObservedHostedBrowser(Profile& profile);
bool IsObservedStrayBrowser(BrowserWindowInterface& browser);
void ObserveHostedTabStrip(BrowserWindowInterface& browser);
void ActivateHostedTab(content::WebContents& page);
void RecordHostedTabOpener(content::WebContents& page,
                           content::WebContents& source,
                           const GURL& target);
bool AdoptHostedTab(content::WebContents& page,
                    content::WebContents* opener,
                    const GURL& target,
                    bool background,
                    CraHostedTabRoute route,
                    CraHostedTabAdopter adopter);

}  // namespace cra
#endif
