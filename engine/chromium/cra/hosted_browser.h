#ifndef CRA_HOSTED_BROWSER_H_
#define CRA_HOSTED_BROWSER_H_

class BrowserWindowInterface;
class Profile;

namespace cra {

// Makes an unshown Chromium Browser whose Views never adopt Cra's pages.
BrowserWindowInterface* CreateHostedBrowser(Profile& profile);
bool IsHostedBrowser(const BrowserWindowInterface& browser);

// Close Cra's private hosts when its last incognito window closes. Chromium
// owns their off-the-record profiles and releases them after the last host.
void EndHostedIncognitoSession();

}  // namespace cra

#endif  // CRA_HOSTED_BROWSER_H_
