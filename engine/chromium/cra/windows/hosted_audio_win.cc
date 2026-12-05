#include "cra/windows/hosted_audio_win.h"

#include "chrome/browser/ui/tabs/tab_muted_utils.h"
#include "content/public/browser/cra_windowless_page.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/web_contents.h"
#include "cra/windows/hosted_web_contents.h"
#include "ui/views/controls/webview/cra_hosted_page.h"

namespace {

content::WebContents* LiveHostedPage(CraWindowsPage* page) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  return contents && !contents->IsBeingDestroyed() &&
                 (contents->GetUserData(views::CraHostedPageKey()) ||
                  content::IsCraWindowlessPage(contents))
             ? contents
             : nullptr;
}

}  // namespace

int __cdecl CraSetHostedAudioMuted(CraWindowsPage* page, int muted) {
  auto* contents = LiveHostedPage(page);
  if (!contents || (muted != 0 && muted != 1)) {
    return 0;
  }
  if (content::IsCraWindowlessPage(contents)) {
    return muted == 1;
  }
  // This is Chrome's tab speaker action, including its mute reason. Setting
  // WebContents directly loses the user's override when a site navigates.
  return SetTabAudioMuted(contents, muted != 0, TabMutedReason::kAudioIndicator,
                          {});
}

int __cdecl CraHostedAudioMuted(CraWindowsPage* page) {
  auto* contents = LiveHostedPage(page);
  return contents ? static_cast<int>(contents->IsAudioMuted()) : -1;
}

int __cdecl CraHostedSoundUncontrollable(CraWindowsPage* page) {
  auto* contents = LiveHostedPage(page);
  if (!contents) {
    return -1;
  }
  auto* session = content::MediaSession::GetIfExists(contents);
  auto info = session ? session->GetMediaSessionInfoSync() : nullptr;
  return !info || !info->is_controllable;
}
