#include "cra/windows/hosted_windowless_page.h"

#include <utility>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/supports_user_data.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/extensions/chrome_extension_web_contents_observer.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/cra_windowless_page.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/geometry/size.h"

namespace cra {

HostedWindowlessPage::HostedWindowlessPage(Profile& profile)
    : profile_(std::make_unique<ScopedProfileKeepAlive>(
          &profile, ProfileKeepAliveOrigin::kHeadlessCommand)) {
  content::WebContents::CreateParams params(&profile);
  params.initially_hidden = true;
  contents_ = content::WebContents::Create(params);
  contents_->SetUserData(&content::kCraWindowlessPage,
                         std::make_unique<base::SupportsUserData::Data>());
  extensions::ChromeExtensionWebContentsObserver::CreateForWebContents(contents_.get());
  contents_->SetDelegate(this);
  contents_->Resize(gfx::Rect(1280, 800));
  contents_->SetAudioMuted(true);
  capture_ = contents_->IncrementCapturerCount(
      gfx::Size(1280, 800), /*stay_hidden=*/false, /*stay_awake=*/true,
      /*is_activity=*/false);
}

HostedWindowlessPage::~HostedWindowlessPage() = default;

bool HostedWindowlessPage::ObserveProtocol(void* context,
                                          CraWindowlessPageMessage callback) {
  if (!callback || !contents_ || protocol_) {
    return false;
  }
  protocol_ = WindowlessPageProtocol::Attach(*contents_, context, callback);
  return protocol_ != nullptr;
}

bool HostedWindowlessPage::SendProtocol(int id, const char* method,
                                       const char* params, size_t size) {
  return !closing_ && protocol_ && protocol_->Send(id, method, params, size);
}

void HostedWindowlessPage::RequestClose() {
  if (closing_ || !contents_) {
    return;
  }
  closing_ = true;
  // The renderer can ask to close from inside its delegate callback.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&HostedWindowlessPage::FinishClose,
                                weak_.GetWeakPtr()));
}

void HostedWindowlessPage::CloseContents(content::WebContents* source) {
  if (source == contents_.get() && !closing_) {
    closed_by_page_ = !browser_shutdown::IsTryingToQuit() &&
                      !browser_shutdown::HasShutdownStarted();
    RequestClose();
  }
}

void HostedWindowlessPage::FinishClose() {
  capture_.RunAndReset();
  contents_.reset();
  protocol_.reset();
}

void HostedWindowlessPage::CanDownload(const GURL&, const std::string&,
                                       base::OnceCallback<void(bool)> callback) {
  std::move(callback).Run(false);
}

bool HostedWindowlessPage::IsWebContentsCreationOverridden(
    content::RenderFrameHost*, content::SiteInstance*,
    content::mojom::WindowContainerType, const GURL&, const std::string&,
    const GURL&) {
  // The base delegate returns null for its custom WebContents.
  return true;
}

bool HostedWindowlessPage::ShouldSuppressDialogs(content::WebContents*) {
  return true;
}

}  // namespace cra
