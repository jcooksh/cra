#include "cra/windows/hosted_audio_win.h"

#include <algorithm>
#include <cstdint>
#include <memory>
#include <optional>
#include <string_view>
#include <utility>

#include "base/json/json_writer.h"
#include "base/supports_user_data.h"
#include "base/values.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/ui/tabs/tab_muted_utils.h"
#include "content/public/browser/cra_windowless_page.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/web_contents.h"
#include "cra/windows/hosted_web_contents.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "services/media_session/public/mojom/media_session.mojom.h"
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

using MediaInfo = media_session::mojom::MediaSessionInfo;
using MediaAction = media_session::mojom::MediaSessionAction;
using Microphone = media_session::mojom::MicrophoneState;
using Camera = media_session::mojom::CameraState;

constexpr int kMediaSessionObserverKey = 0;

constexpr struct {
  MediaAction action;
  std::string_view name;
} kMediaActions[] = {
    {MediaAction::kPlay, "play"},
    {MediaAction::kPause, "pause"},
    {MediaAction::kPreviousTrack, "previoustrack"},
    {MediaAction::kNextTrack, "nexttrack"},
    {MediaAction::kSeekBackward, "seekbackward"},
    {MediaAction::kSeekForward, "seekforward"},
    {MediaAction::kSkipAd, "skipad"},
    {MediaAction::kStop, "stop"},
    {MediaAction::kToggleMicrophone, "togglemicrophone"},
    {MediaAction::kToggleCamera, "togglecamera"},
    {MediaAction::kHangUp, "hangup"},
    {MediaAction::kPreviousSlide, "previousslide"},
    {MediaAction::kNextSlide, "nextslide"},
};

int StateForCallback(MediaInfo::SessionState state) {
  switch (state) {
    case MediaInfo::SessionState::kInactive:
      return 0;
    case MediaInfo::SessionState::kActive:
      return 1;
    case MediaInfo::SessionState::kDucking:
      return 2;
    case MediaInfo::SessionState::kSuspended:
      return 3;
  }
}

class MediaSessionObserver : public base::SupportsUserData::Data,
                             public media_session::mojom::MediaSessionObserver {
 public:
  MediaSessionObserver(content::WebContents* contents,
                       void* context,
                       CraHostedMediaSessionEvent callback)
      : context_(reinterpret_cast<uintptr_t>(context)), callback_(callback) {
    content::MediaSession::Get(contents)->AddObserver(
        receiver_.BindNewPipeAndPassRemote());
  }

  void MediaSessionInfoChanged(
      media_session::mojom::MediaSessionInfoPtr info) override {
    if (!info) {
      return;
    }
    std::pair state(StateForCallback(info->state), info->is_controllable);
    if (state != last_state_) {
      last_state_ = state;
      callback_(reinterpret_cast<void*>(context_), state.first, state.second);
    }
    if (info->microphone_state != microphone_ || info->camera_state != camera_) {
      microphone_ = info->microphone_state;
      camera_ = info->camera_state;
      callback_(reinterpret_cast<void*>(context_), -1, 0);
    }
  }

  void MediaSessionActionsChanged(
      const std::vector<MediaAction>& actions) override {
    if (actions != actions_) {
      actions_ = actions;
      callback_(reinterpret_cast<void*>(context_), -1, 0);
    }
  }

  void MediaSessionMetadataChanged(
      const std::optional<media_session::MediaMetadata>& metadata) override {}
  void MediaSessionImagesChanged(
      const base::flat_map<media_session::mojom::MediaSessionImageType,
                           std::vector<media_session::MediaImage>>& images)
      override {}
  void MediaSessionPositionChanged(
      const std::optional<media_session::MediaPosition>& position) override {}

 private:
  const uintptr_t context_;
  const CraHostedMediaSessionEvent callback_;
  std::optional<std::pair<int, bool>> last_state_;
  std::vector<MediaAction> actions_;
  Microphone microphone_ = Microphone::kUnknown;
  Camera camera_ = Camera::kUnknown;
  mojo::Receiver<media_session::mojom::MediaSessionObserver> receiver_{this};
};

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


int __cdecl CraObserveHostedMediaSession(CraWindowsPage* page,
                                         void* context,
                                         CraHostedMediaSessionEvent callback) {
  auto* contents = LiveHostedPage(page);
  if (!contents || content::IsCraWindowlessPage(contents)) {
    return 0;
  }
  if (!callback && !context) {
    contents->RemoveUserData(&kMediaSessionObserverKey);
    return 1;
  }
  if (!callback || !context || contents->GetUserData(&kMediaSessionObserverKey)) {
    return 0;
  }
  contents->SetUserData(&kMediaSessionObserverKey,
                        std::make_unique<MediaSessionObserver>(contents, context,
                                                               callback));
  return 1;
}

int __cdecl CraHostedMediaSession(CraWindowsPage* page,
                                  const char* action,
                                  void* context,
                                  CraHostedMediaSessionReply callback) {
  auto* contents = LiveHostedPage(page);
  if (!contents || content::IsCraWindowlessPage(contents) || !context ||
      !callback) {
    return 0;
  }
  auto* session = content::MediaSession::GetIfExists(contents);
  const auto actions = session ? session->GetMediaSessionActionsSync()
                               : std::vector<MediaAction>{};
  const auto routes = [&](MediaAction value) {
    return std::ranges::find(actions, value) != actions.end();
  };
  base::DictValue result;
  if (action) {
    auto entry = std::ranges::find(kMediaActions, std::string_view(action),
                                   [](const auto& item) { return item.name; });
    if (entry == std::end(kMediaActions)) {
      return 0;
    }
    const bool handled = routes(entry->action);
    if (handled) {
      session->DidReceiveAction(entry->action);
    }
    result.Set("handled", handled);
  } else {
    base::ListValue names;
    for (const auto& entry : kMediaActions) {
      if (routes(entry.action)) {
        names.Append(entry.name);
      }
    }
    result.Set("actions", std::move(names));
    result.Set("pictureInPicture",
               PictureInPictureWindowManager::GetInstance()->GetWebContents() ==
                   contents);
    auto info = session ? session->GetMediaSessionInfoSync() : nullptr;
    if (info && info->microphone_state != Microphone::kUnknown) {
      result.Set("microphone",
                  info->microphone_state == Microphone::kUnmuted ? "on" : "off");
    }
    if (info && info->camera_state != Camera::kUnknown) {
      result.Set("camera",
                  info->camera_state == Camera::kTurnedOn ? "on" : "off");
    }
  }
  auto json = base::WriteJson(result);
  if (!json) {
    return 0;
  }
  callback(context, json->c_str());
  return 1;
}
