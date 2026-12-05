#ifndef CRA_HOSTED_BROWSER_H_
#define CRA_HOSTED_BROWSER_H_

class BrowserWindowInterface;
class Profile;

namespace cra {

// Makes an unshown Chromium Browser whose Views never adopt Cra's pages.
BrowserWindowInterface* CreateHostedBrowser(Profile& profile);
bool IsHostedBrowser(const BrowserWindowInterface& browser);

}  // namespace cra

#endif  // CRA_HOSTED_BROWSER_H_
