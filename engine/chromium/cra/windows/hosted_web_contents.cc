#include "cra/windows/hosted_web_contents.h"

#include <algorithm>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <utility>

#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/scoped_multi_source_observation.h"
#include "base/scoped_observation.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/strings/string_view_util.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/cra_engine_hooks.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/extensions/menu_manager.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/media/webrtc/media_stream_capture_indicator.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "chrome/browser/ui/exclusive_access/exclusive_access_bubble_type.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/unload_controller.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/common/chrome_constants.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/cra_approved_link_drop.h"
#include "content/public/browser/media_player_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/picture_in_picture_window_controller.h"
#include "content/public/browser/reload_type.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/ssl_status.h"
#include "content/public/browser/video_picture_in_picture_window_controller.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "cra/chrome_command.h"
#include "cra/hosted_browser.h"
#include "cra/history_search.h"
#include "cra/CraContentBlocker.h"
#include "base/json/json_writer.h"
#include "cra/preference_json.h"
#include "cra/profile_privacy.h"
#include "cra/protocol_handler_sites.h"
#include "cra/secure_dns.h"
#include "components/blocked_content/popup_blocker_tab_helper.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/url_formatter/url_formatter.h"
#include "cra/page_devtools.h"
#include "cra/page_find.h"
#include "cra/page_menu_labels.h"
#include "components/find_in_page/find_result_observer.h"
#include "cra/windows/hosted_document_start_win.h"
#include "cra/windows/hosted_page_zoom_win.h"
#include "cra/windows/hosted_tab_adoption_win.h"
#include "cra/windows/hosted_windowless_page.h"
#include "cra/windows/hosted_translate_win.h"
#include "extensions/browser/disable_reason.h"
#include "extensions/browser/extension_prefs.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/management_policy.h"
#include "extensions/browser/permissions/site_permissions_helper.h"
#include "extensions/browser/permissions_manager.h"
#include "extensions/browser/uninstall_reason.h"
#include "extensions/common/api/extension_action/action_info.h"
#include "net/base/net_errors.h"
#include "net/cert/x509_util.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/menus/simple_menu_model.h"
#include "ui/native_theme/native_theme.h"
#include "ui/base/base_window.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/geometry/point_f.h"
#include "ui/views/controls/webview/cra_hosted_page.h"
#include "url/gurl.h"
#include "url/origin.h"
#include "url/url_constants.h"

struct CraWindowsPage final : public content::WebContentsObserver,
                              public find_in_page::FindResultObserver,
                              public MediaStreamCaptureIndicator::Observer {
  explicit CraWindowsPage(content::WebContents* page);
  explicit CraWindowsPage(std::unique_ptr<cra::HostedWindowlessPage> agent);
  ~CraWindowsPage() override;

  void SetObserver(void* context, CraPageObserver callback);
  void AnnounceAdoptedState();
  void DidOpenRequestedURL(content::WebContents*, content::RenderFrameHost*, const GURL&,
                           const content::Referrer&, WindowOpenDisposition, ui::PageTransition,
                           bool, bool) override;
  void RequestNewTab(const GURL& url, bool background) { Notify(CraPageNewTabRequested, &url, background); }
  void RequestLinkWindow(const GURL& url, CraHostedLinkWindow kind);
  void ReportExclusiveAccess(int notice, bool force_update);
  void ReportDevTools(bool opened);
  void ReportBlockedPopups();
  void RequestVideoPictureInPicture(bool automatic);
  void CancelVideoPictureInPictureRequest() { ++picture_in_picture_request_; }
  void OnFindResultAvailable(content::WebContents* page) override;
  void OnFindTabHelperDestroyed(find_in_page::FindTabHelper* helper) override;
  cra::PageFindSession find_session;
  raw_ptr<find_in_page::FindTabHelper> find_helper = nullptr;
  raw_ptr<void> find_context = nullptr;
  CraHostedFindResult find_callback = nullptr;
  void ProbeBackgroundColor(bool dark_canvas);
  void OnBackgroundColorChanged() override;
  void RenderFrameCreated(content::RenderFrameHost* frame) override;
  void RenderFrameHostChanged(content::RenderFrameHost* old_host,
                              content::RenderFrameHost* new_host) override;
  void RenderViewReady() override;
  void DidStartNavigation(content::NavigationHandle* handle) override;
  void DidFinishNavigation(content::NavigationHandle* handle) override;
  void DidStartLoading() override;
  void DidFirstVisuallyNonEmptyPaint() override;
  void DidStopLoading() override;
  void DidFinishLoad(content::RenderFrameHost* frame, const GURL& url) override;
  void TitleWasSet(content::NavigationEntry* entry) override;
  void MediaPictureInPictureChanged(bool is_picture_in_picture) override;
  void OnAudioStateChanged(bool audible) override;
  void MediaStartedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id) override;
  void MediaStoppedPlaying(const MediaPlayerInfo& info,
                           const content::MediaPlayerId& id,
                           MediaStoppedReason reason) override;
  void DidToggleFullscreenModeForTab(bool entered_fullscreen,
                                    bool will_cause_resize) override;
  void WebContentsDestroyed() override;
  void OnIsCapturingVideoChanged(content::WebContents* page, bool capturing) override;
  void OnIsCapturingAudioChanged(content::WebContents* page, bool capturing) override;
  bool IsCapturingUserMedia() const;

  base::WeakPtr<content::WebContents> contents;
  std::unique_ptr<cra::HostedWindowlessPage> agent;

 private:
  struct Event {
    int kind;
    std::string url;
    std::string title;
    bool can_back;
    bool can_forward;
    int status;
    uint64_t background_epoch;
  };

  void Notify(CraPageEvent kind, const GURL* target = nullptr, int status = 0);
  void Deliver(Event event);
  void NotifyVideoPictureInPicture();
  bool CanRequestVideoPictureInPicture(bool automatic) const;
  void LookForVideoPictureInPicture(content::RenderFrameHost& frame,
                                   bool primary, bool automatic,
                                   uint64_t request, base::TimeTicks deadline);
  void DidLookForVideoPictureInPicture(content::WeakDocumentPtr document,
                                       bool primary, bool automatic,
                                       uint64_t request, base::TimeTicks deadline,
                                       base::Value found);
  void NotifyMediaCapture(content::WebContents* page);
  void ReportBackgroundColor();
  void ApplyPageCanvas(content::RenderWidgetHostView* view) const;
  bool IsHostedFullscreen() const;
  void NotifyExclusiveAccess(bool force_update);

  int exclusive_access_notice_ = EXCLUSIVE_ACCESS_BUBBLE_TYPE_NONE;
  bool announced_fullscreen_ = false;
  bool announced_devtools_ = false;
  std::optional<SkColor> page_canvas_;
  std::optional<int64_t> pending_primary_navigation_;
  uint64_t background_epoch_ = 0;

  std::set<content::MediaPlayerId> sounding_;
  uint64_t picture_in_picture_request_ = 0;
  CraPageVideoPictureInPictureState picture_in_picture_ =
      CraVideoPictureInPictureClosed;
  raw_ptr<void> context_ = nullptr;
  CraPageObserver observer_ = nullptr;
  base::ScopedObservation<MediaStreamCaptureIndicator,
                          MediaStreamCaptureIndicator::Observer>
      media_capture_{this};
  base::WeakPtrFactory<CraWindowsPage> weak_factory_{this};
};

namespace {

bool CanTargetVideoPictureInPicture(content::RenderFrameHost& frame) {
  const auto& origin = frame.GetLastCommittedOrigin();
  return frame.IsActive() && frame.IsRenderFrameLive() &&
         !frame.IsNestedWithinFencedFrame() &&
         (origin.scheme() == url::kHttpScheme || origin.scheme() == url::kHttpsScheme ||
          origin.scheme() == url::kFileScheme);
}

// The video selection in CraCore's PictureInPictureRequest: prefer playing,
// then larger videos. The isolated world protects the look from page overrides.
std::u16string VideoPictureInPictureScript(bool automatic, bool request) {
  std::u16string script = uR"JS(((automatic, request) => {
    if (!document.pictureInPictureEnabled || document.pictureInPictureElement) return false;
    const area = video => {
      const rect = video.getBoundingClientRect();
      return rect.width * rect.height;
    };
    const video = [...document.querySelectorAll('video')]
      .filter(video => !video.disablePictureInPicture && video.readyState >= 1)
      .filter(video => !automatic || (!video.paused && !video.ended && !video.muted &&
                      video.volume > 0 && video.videoWidth > 0 && area(video) >= 20000))
      .sort((a, b) => Number(a.paused) - Number(b.paused) || area(b) - area(a))[0];
    if (!video) return false;
    if (request) video.requestPictureInPicture().catch(() => {});
    return true;
  })()JS";
  script += automatic ? u"true," : u"false,";
  script += request ? u"true)" : u"false)";
  return script;
}

const void* HostedPageHandleKey() {
  static const char key = 0;
  return &key;
}

struct HostedPageHandle final : base::SupportsUserData::Data {
  explicit HostedPageHandle(CraWindowsPage* page) : page(page) {}
  const raw_ptr<CraWindowsPage> page;
};

CraWindowsPage* FindHostedPage(content::WebContents* contents) {
  if (!contents || contents->IsBeingDestroyed()) {
    return nullptr;
  }
  auto* handle =
      static_cast<HostedPageHandle*>(contents->GetUserData(HostedPageHandleKey()));
  return handle ? handle->page.get() : nullptr;
}

constexpr int kOpenLinkLittleWindow = cra::kCraMenuFirst + 2;

bool CanOpenLinkWindow(const content::ContextMenuParams& params) {
  return params.link_url.is_valid() && params.link_url.SchemeIsHTTPOrHTTPS();
}

struct PageMenuSettings {
  std::u16string tab_title = u"Open Link in New Tab";
  bool background = true;
  CraHostedImageTitle image_title = nullptr;
};

PageMenuSettings& MenuSettings() {
  static base::NoDestructor<PageMenuSettings> settings;
  return *settings;
}

std::optional<std::u16string> ImageSearchTitle(const std::u16string& lens) {
  std::optional<std::u16string> title;
  MenuSettings().image_title(base::UTF16ToUTF8(lens).c_str(), &title, [](void* context, const char* text) {
    if (text) {
      *static_cast<std::optional<std::u16string>*>(context) = base::UTF8ToUTF16(text);
    }
  });
  return title;
}

void BuildHostedLinkMenu(content::WebContents* contents,
                         const content::ContextMenuParams& params,
                         ui::SimpleMenuModel* model) {
  if (!FindHostedPage(contents)) {
    return;
  }
  if (MenuSettings().image_title) {
    cra::SetImageSearchMenuItem(model, &ImageSearchTitle);
  }
  if (!CanOpenLinkWindow(params)) {
    return;
  }
  cra::SetNewTabMenuItem(model, MenuSettings().tab_title);
  if (contents->GetBrowserContext()->IsOffTheRecord()) {
    return;
  }
  if (const auto row = model->GetIndexOfCommandId(IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW)) {
    model->InsertItemAt(*row + 1, kOpenLinkLittleWindow, u"Open Link in Little Window");
  }
}

bool RunHostedPageMenuCommand(content::WebContents* contents,
                          const content::ContextMenuParams& params,
                          int command) {
  auto* page = FindHostedPage(contents);
  if (!page) {
    return false;
  }
  CraHostedLinkWindow kind;
  switch (command) {
    case cra::kOpenLinkNewTabCommand:
      if (CanOpenLinkWindow(params)) {
        page->RequestNewTab(params.link_url, MenuSettings().background);
      }
      return true;
    case IDC_CONTENT_CONTEXT_TRANSLATE:
      return cra::RequestHostedPageTranslation(contents);
    case IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW:
      kind = CraHostedLinkNewWindow;
      break;
    case IDC_CONTENT_CONTEXT_OPENLINKOFFTHERECORD:
      kind = CraHostedLinkIncognitoWindow;
      break;
    case kOpenLinkLittleWindow:
      if (contents->GetBrowserContext()->IsOffTheRecord()) {
        return true;
      }
      kind = CraHostedLinkLittleWindow;
      break;
    default:
      return false;
  }
  // Only Chromium's filtered page link belongs on the app's window-opening
  // path. Consume the handled command even if its page is closing.
  if (CanOpenLinkWindow(params)) {
    page->RequestLinkWindow(params.link_url, kind);
  }
  return true;
}

bool ObserveHostedDevTools(content::WebContents* contents,
                           std::optional<bool> opened) {
  auto* page = FindHostedPage(contents);
  if (!page) {
    return false;
  }
  if (opened) {
    page->ReportDevTools(*opened);
  }
  return true;
}

bool ObserveHostedExclusiveAccess(content::WebContents* contents,
                                  int notice,
                                  bool force_update) {
  if (auto* page = FindHostedPage(contents)) {
    page->ReportExclusiveAccess(notice, force_update);
  }
  // Preserve Chromium's native security notice and dismissal behavior.
  return false;
}

}  // namespace

void cra::InstallWindowsHostedExclusiveAccessHook() {
  g_exclusive_access_notice = &ObserveHostedExclusiveAccess;
}

void cra::InstallWindowsHostedPageMenuHooks() {
  g_page_menu_built = &BuildHostedLinkMenu;
  g_page_menu_command = &RunHostedPageMenuCommand;
  g_hosted_devtools_state = &ObserveHostedDevTools;
}

CraWindowsPage::CraWindowsPage(content::WebContents* page)
    : content::WebContentsObserver(page), contents(page->GetWeakPtr()) {
  page->SetUserData(HostedPageHandleKey(), std::make_unique<HostedPageHandle>(this));
}

CraWindowsPage::CraWindowsPage(std::unique_ptr<cra::HostedWindowlessPage> page)
    : CraWindowsPage(page->contents()) {
  agent = std::move(page);
}

void CraWindowsPage::DidOpenRequestedURL(content::WebContents* opened,
                                             content::RenderFrameHost*,
                                             const GURL& target,
                                             const content::Referrer&,
                                             WindowOpenDisposition,
                                             ui::PageTransition,
                                             bool, bool) {
  if (contents && opened && contents.get() != opened) {
    cra::RecordHostedTabOpener(*opened, *contents, target);
  }
}

void CraWindowsPage::AnnounceAdoptedState() {
  if (!contents) {
    return;
  }
  auto* entry = contents->GetController().GetLastCommittedEntry();
  if (entry) {
    const auto& url = entry->GetURL();
    Notify(CraPageCommitted, &url);
    if (!contents->IsLoading()) {
      Notify(CraPageLoadFinished, &url, entry->GetHttpStatusCode());
    }
  }
  if (contents->IsLoading()) {
    Notify(CraPageLoadingStarted);
  }
}

void CraWindowsPage::RequestLinkWindow(const GURL& url, CraHostedLinkWindow kind) {
  Notify(CraPageLinkWindowRequested, &url, kind);
}

void CraWindowsPage::ReportExclusiveAccess(int notice, bool force_update) {
  exclusive_access_notice_ = notice;
  NotifyExclusiveAccess(force_update);
}

void CraWindowsPage::ReportDevTools(bool opened) {
  if (!opened || announced_devtools_ != opened) {
    announced_devtools_ = opened;
    Notify(CraPageDevToolsChanged, nullptr, opened);
  }
}

void CraWindowsPage::DidToggleFullscreenModeForTab(bool, bool) {
  const bool fullscreen = IsHostedFullscreen();
  if (announced_fullscreen_ != fullscreen) {
    announced_fullscreen_ = fullscreen;
    Notify(CraPageFullscreenChanged, nullptr, fullscreen);
  }
  NotifyExclusiveAccess(false);
}

bool CraWindowsPage::IsHostedFullscreen() const {
  return contents && cra::g_hosted_fullscreen_state &&
         cra::g_hosted_fullscreen_state(contents.get()) == 1;
}

void CraWindowsPage::NotifyExclusiveAccess(bool force_update) {
  int notice = exclusive_access_notice_;
  // Windows' native embedded fullscreen is outside Chromium's browser-window
  // fullscreen controller. Keep it combined with the controller's lock state.
  if (IsHostedFullscreen()) {
    if (notice == EXCLUSIVE_ACCESS_BUBBLE_TYPE_NONE) {
      notice = EXCLUSIVE_ACCESS_BUBBLE_TYPE_FULLSCREEN_EXIT_INSTRUCTION;
    } else if (notice == EXCLUSIVE_ACCESS_BUBBLE_TYPE_POINTERLOCK_EXIT_INSTRUCTION) {
      notice = EXCLUSIVE_ACCESS_BUBBLE_TYPE_FULLSCREEN_POINTERLOCK_EXIT_INSTRUCTION;
    }
  }
  Notify(CraPageExclusiveAccessChanged, nullptr, (notice << 1) | force_update);
}

void CraWindowsPage::OnFindResultAvailable(content::WebContents* page) {
  if (!find_callback || !find_helper || !find_session.generation().is_valid()) {
    return;
  }
  const auto& result = find_helper->find_result();
  find_callback(find_context, find_session.generation().AsLowercaseString().c_str(),
                find_session.quote(), result.number_of_matches(),
                result.active_match_ordinal(), result.request_id(), result.final_update());
}

void CraWindowsPage::OnFindTabHelperDestroyed(find_in_page::FindTabHelper* helper) {
  find_helper = nullptr;
  find_callback = nullptr;
}

CraWindowsPage::~CraWindowsPage() {
  if (find_helper) {
    find_helper->RemoveObserver(this);
  }
  if (contents) {
    contents->RemoveUserData(HostedPageHandleKey());
    content::SetCraApprovedLinkDropHandler(contents.get(), {});
  }
  if (agent) {
    Observe(nullptr);
    agent.reset();
  }
}

void CraWindowsPage::SetObserver(void* context, CraPageObserver callback) {
  weak_factory_.InvalidateWeakPtrs();
  context_ = callback ? context : nullptr;
  observer_ = callback;
  picture_in_picture_ = CraVideoPictureInPictureClosed;
  announced_fullscreen_ = false;
  media_capture_.Reset();
  if (observer_) {
    if (contents) {
      cra::SuppressHostedZoomBubble(*contents);
    }
    media_capture_.Observe(MediaCaptureDevicesDispatcher::GetInstance()
                               ->GetMediaStreamCaptureIndicator()
                               .get());
    if (IsCapturingUserMedia()) {
      Notify(CraPageMediaCaptureChanged, nullptr, 1);
    }
    if (IsHostedFullscreen()) {
      announced_fullscreen_ = true;
      Notify(CraPageFullscreenChanged, nullptr, true);
      NotifyExclusiveAccess(false);
    }
    NotifyVideoPictureInPicture();
    ReportBackgroundColor();
    if (contents && contents->IsCurrentlyAudible()) {
      Notify(CraPageAudibleChanged, nullptr, 1);
    }
    if (!sounding_.empty()) {
      Notify(CraPageSoundPlayingChanged, nullptr, 1);
    }
  }
}

void CraWindowsPage::ApplyPageCanvas(content::RenderWidgetHostView* view) const {
  if (view && page_canvas_) {
    view->SetBackgroundColor(*page_canvas_);
  }
}

void CraWindowsPage::ProbeBackgroundColor(bool dark_canvas) {
  if (agent || !contents || contents->IsBeingDestroyed()) {
    return;
  }
  page_canvas_ = dark_canvas ? SK_ColorBLACK : SK_ColorWHITE;
  ApplyPageCanvas(contents->GetRenderWidgetHostView());
  ReportBackgroundColor();
}

void CraWindowsPage::RenderFrameCreated(content::RenderFrameHost* frame) {
  if (!frame->GetParent()) {
    ApplyPageCanvas(frame->GetView());
  }
}

void CraWindowsPage::RenderFrameHostChanged(content::RenderFrameHost*,
                                            content::RenderFrameHost* frame) {
  if (frame && !frame->GetParent()) {
    ApplyPageCanvas(frame->GetView());
  }
}

void CraWindowsPage::RenderViewReady() {
  if (contents) {
    ApplyPageCanvas(contents->GetRenderWidgetHostView());
  }
}

void CraWindowsPage::OnBackgroundColorChanged() {
  ReportBackgroundColor();
}

void CraWindowsPage::ReportBackgroundColor() {
  if (agent || pending_primary_navigation_ || !contents || contents->IsBeingDestroyed()) {
    return;
  }
  // GetBackgroundColor reads the primary Page's renderer metadata. The widget
  // can still show the startup fallback without a renderer background report.
  const auto color = contents->GetBackgroundColor();
  Notify(CraPageBackgroundColorChanged, nullptr,
         color ? static_cast<int>(*color & 0x00FFFFFFu) : -1);
}

void CraWindowsPage::ReportBlockedPopups() {
  if (!agent) {
    Notify(CraPageBlockedPopupsChanged);
  }
}

void CraWindowsPage::DidStartNavigation(content::NavigationHandle* handle) {
  if (handle->IsInPrimaryMainFrame() && !handle->IsSameDocument()) {
    pending_primary_navigation_ = handle->GetNavigationId();
    ++background_epoch_;
    CancelVideoPictureInPictureRequest();
    Notify(CraPageNavigationStarted, &handle->GetURL());
    if (!agent) {
      Notify(CraPageBackgroundColorChanged, nullptr, -1);
    }
  }
}

void CraWindowsPage::DidFinishNavigation(content::NavigationHandle* handle) {
  if (!handle->IsInPrimaryMainFrame()) {
    return;
  }
  if (handle->HasCommitted()) {
    Notify(CraPageCommitted);
  }
  const int error = handle->GetNetErrorCode();
  if (error != net::OK && error != net::ERR_ABORTED) {
    Notify(CraPageLoadFailed, &handle->GetURL(), error);
  }
  if (!handle->IsSameDocument() && pending_primary_navigation_ == handle->GetNavigationId()) {
    pending_primary_navigation_.reset();
    ReportBackgroundColor();
  }
}

void CraWindowsPage::DidStartLoading() {
  Notify(CraPageLoadingStarted);
}

void CraWindowsPage::DidFirstVisuallyNonEmptyPaint() {
  // Chromium may suppress its color-change notification when the next page
  // paints the same color as the previous one.
  ReportBackgroundColor();
}

void CraWindowsPage::DidStopLoading() {
  Notify(CraPageLoadingStopped);
}

void CraWindowsPage::DidFinishLoad(content::RenderFrameHost* frame,
                                   const GURL& url) {
  if (frame->IsInPrimaryMainFrame() && contents && !contents->IsBeingDestroyed()) {
    auto* entry = contents->GetController().GetLastCommittedEntry();
    Notify(CraPageLoadFinished, nullptr, entry ? entry->GetHttpStatusCode() : 0);
  }
}

void CraWindowsPage::TitleWasSet(content::NavigationEntry* entry) {
  Notify(CraPageTitleChanged);
}

void CraWindowsPage::MediaPictureInPictureChanged(bool) {
  NotifyVideoPictureInPicture();
}

void CraWindowsPage::OnAudioStateChanged(bool audible) {
  Notify(CraPageAudibleChanged, nullptr, audible);
}

void CraWindowsPage::MediaStartedPlaying(const MediaPlayerInfo& info,
                                         const content::MediaPlayerId& id) {
  NotifyVideoPictureInPicture();
  if (info.has_audio && sounding_.insert(id).second && sounding_.size() == 1) {
    Notify(CraPageSoundPlayingChanged, nullptr, 1);
  }
}

void CraWindowsPage::MediaStoppedPlaying(const MediaPlayerInfo&,
                                         const content::MediaPlayerId& id,
                                         MediaStoppedReason) {
  NotifyVideoPictureInPicture();
  if (sounding_.erase(id) && sounding_.empty()) {
    Notify(CraPageSoundPlayingChanged, nullptr, 0);
  }
}

bool CraWindowsPage::CanRequestVideoPictureInPicture(bool automatic) const {
  return !agent && contents && !contents->IsBeingDestroyed() &&
         !pending_primary_navigation_ && !contents->GetController().GetPendingEntry() &&
         !browser_shutdown::IsTryingToQuit() && !browser_shutdown::HasShutdownStarted() &&
         (!automatic || (contents->IsCurrentlyAudible() && !contents->IsAudioMuted()));
}

void CraWindowsPage::RequestVideoPictureInPicture(bool automatic) {
  CancelVideoPictureInPictureRequest();
  if (!CanRequestVideoPictureInPicture(automatic)) {
    return;
  }
  if (contents->HasPictureInPictureVideo()) {
    if (!automatic) {
      CraCloseHostedVideoPictureInPicture(this, 0);
    }
    return;
  }
  auto* primary = contents->GetPrimaryMainFrame();
  if (primary && CanTargetVideoPictureInPicture(*primary)) {
    LookForVideoPictureInPicture(*primary, true, automatic,
                                picture_in_picture_request_,
                                base::TimeTicks::Now() + base::Seconds(1));
  }
}

void CraWindowsPage::LookForVideoPictureInPicture(content::RenderFrameHost& frame,
                                                   bool primary, bool automatic,
                                                   uint64_t request,
                                                   base::TimeTicks deadline) {
  frame.ExecuteJavaScriptInIsolatedWorld(
      VideoPictureInPictureScript(automatic, false),
      base::BindOnce(&CraWindowsPage::DidLookForVideoPictureInPicture,
                     weak_factory_.GetWeakPtr(), frame.GetWeakDocumentPtr(),
                     primary, automatic, request, deadline),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

void CraWindowsPage::DidLookForVideoPictureInPicture(
    content::WeakDocumentPtr document, bool primary, bool automatic,
    uint64_t request, base::TimeTicks deadline, base::Value found) {
  auto* frame = document.AsRenderFrameHostIfValid();
  if (request != picture_in_picture_request_ || base::TimeTicks::Now() > deadline ||
      !CanRequestVideoPictureInPicture(automatic) ||
      contents->HasPictureInPictureVideo() || !frame ||
      !CanTargetVideoPictureInPicture(*frame)) {
    return;
  }
  if (found.GetIfBool().value_or(false)) {
    // Run the request with a gesture in only the eligible document.
    CancelVideoPictureInPictureRequest();
    frame->ExecuteJavaScriptWithUserGestureForTests(
        VideoPictureInPictureScript(automatic, true), base::NullCallback(),
        ISOLATED_WORLD_ID_CHROME_INTERNAL);
    return;
  }
  if (primary && frame == contents->GetPrimaryMainFrame()) {
    frame->ForEachRenderFrameHost([&](content::RenderFrameHost* child) {
      if (child != frame && CanTargetVideoPictureInPicture(*child)) {
        LookForVideoPictureInPicture(*child, false, automatic, request, deadline);
      }
    });
  }
}

void CraWindowsPage::NotifyVideoPictureInPicture() {
  if (!observer_ || !contents || contents->IsBeingDestroyed()) {
    return;
  }
  auto next = CraVideoPictureInPictureClosed;
  if (contents->HasPictureInPictureVideo()) {
    auto* controller = content::PictureInPictureWindowController::
        GetOrCreateVideoPictureInPictureController(contents.get());
    next = controller->IsPlayerActive() ? CraVideoPictureInPicturePlaying
                                        : CraVideoPictureInPicturePaused;
  }
  if (next != picture_in_picture_) {
    picture_in_picture_ = next;
    Notify(CraPageVideoPictureInPictureChanged, nullptr, next);
  }
}

bool CraWindowsPage::IsCapturingUserMedia() const {
  return contents && !contents->IsBeingDestroyed() &&
         MediaCaptureDevicesDispatcher::GetInstance()
             ->GetMediaStreamCaptureIndicator()
             ->IsCapturingUserMedia(contents.get());
}

void CraWindowsPage::OnIsCapturingVideoChanged(content::WebContents* page, bool) {
  NotifyMediaCapture(page);
}

void CraWindowsPage::OnIsCapturingAudioChanged(content::WebContents* page, bool) {
  NotifyMediaCapture(page);
}

void CraWindowsPage::NotifyMediaCapture(content::WebContents* page) {
  if (contents && contents.get() == page) {
    Notify(CraPageMediaCaptureChanged, nullptr, IsCapturingUserMedia());
  }
}

void CraWindowsPage::WebContentsDestroyed() {
  media_capture_.Reset();
  web_contents()->RemoveUserData(HostedPageHandleKey());
  contents.reset();
  Notify(CraPageClosed, nullptr, agent && agent->closed_by_page() ? 1 : 0);
}

void CraWindowsPage::Notify(CraPageEvent kind,
                             const GURL* target,
                             int status) {
  if (!observer_ || !base::SequencedTaskRunner::HasCurrentDefault()) {
    return;
  }
  Event event{kind, {}, {}, false, false, status, background_epoch_};
  if (kind != CraPageClosed) {
    if (!contents || contents->IsBeingDestroyed()) {
      return;
    }
    event.url = (target ? *target : contents->GetVisibleURL()).spec();
    event.title = base::UTF16ToUTF8(contents->GetTitle());
    auto& navigation = contents->GetController();
    event.can_back = navigation.CanGoBack();
    event.can_forward = navigation.CanGoForward();
  }
  // App callbacks can release a page. Deliver after Chromium leaves its
  // observer stack. Replacing the observer cancels older notifications.
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&CraWindowsPage::Deliver,
                                weak_factory_.GetWeakPtr(), std::move(event)));
}

void CraWindowsPage::Deliver(Event event) {
  if (event.kind == CraPageBackgroundColorChanged && event.background_epoch != background_epoch_) {
    return;
  }
  if (observer_ && (contents || event.kind == CraPageClosed)) {
    observer_(context_.get(), event.kind, event.url.empty() ? nullptr : event.url.c_str(),
              event.title.empty() ? nullptr : event.title.c_str(), event.can_back,
              event.can_forward, event.status);
  }
}

namespace {

ProfileManager* HostedProfileManager() {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || !g_browser_process ||
      browser_shutdown::IsTryingToQuit() ||
      browser_shutdown::HasShutdownStarted()) {
    return nullptr;
  }
  return g_browser_process->profile_manager();
}

std::optional<base::FilePath> ProfilePath(ProfileManager& manager,
                                          const wchar_t* folder) {
  const base::FilePath name(folder ? folder : L"Default");
  if (name.empty() || name.IsAbsolute() || name.ReferencesParent() ||
      name != name.BaseName() || name.value() == L".") {
    return std::nullopt;
  }
  return manager.user_data_dir().Append(name);
}

bool IsAvailableNamedProfile(ProfileManager& manager,
                             const base::FilePath& path) {
  if (base::FilePath::CompareEqualIgnoreCase(path.BaseName().value(),
                                             L"Default")) {
    return false;
  }
  auto* entry = manager.GetProfileAttributesStorage()
                    .GetProfileAttributesWithPath(path);
  return entry && !entry->IsOmitted() && !entry->IsSigninRequired();
}

Profile* LoadedHostedProfile(const wchar_t* folder) {
  auto* manager = HostedProfileManager();
  if (!manager) {
    return nullptr;
  }
  const auto path = ProfilePath(*manager, folder);
  if (!path || (folder && !IsAvailableNamedProfile(*manager, *path))) {
    return nullptr;
  }
  auto* profile = manager->GetProfileByPath(*path);
  return profile && profile->IsRegularProfile() ? profile : nullptr;
}

std::multiset<base::FilePath>& PendingHostedProfiles() {
  static base::NoDestructor<std::multiset<base::FilePath>> paths;
  return *paths;
}

class HostedPrivacySettings : public ProfileManagerObserver, public ProfileObserver {
 public:
  void Update(ProfileManager& manager, int https_first, int fingerprinting) {
    if (https_first >= 0) {
      https_first_ = https_first != 0;
    }
    if (fingerprinting >= 0) {
      fingerprinting_ = fingerprinting != 0;
    }
    if (!manager_observation_.IsObserving()) {
      manager_observation_.Observe(&manager);
    }
    for (Profile* profile : manager.GetLoadedProfiles()) {
      OnProfileAdded(profile);
      for (Profile* private_profile : profile->GetAllOffTheRecordProfiles()) {
        Apply(private_profile);
      }
    }
  }

  void OnProfileAdded(Profile* profile) override {
    if (!profiles_.IsObservingSource(profile)) {
      profiles_.AddObservation(profile);
    }
    Apply(profile);
  }
  void OnOffTheRecordProfileCreated(Profile* profile) override { Apply(profile); }
  void OnProfileWillBeDestroyed(Profile* profile) override {
    profiles_.RemoveObservation(profile);
  }
  void OnProfileManagerDestroying() override {
    profiles_.RemoveAllObservations();
    manager_observation_.Reset();
  }

 private:
  void Apply(Profile* profile) {
    if (https_first_.has_value()) {
      cra::ApplyHttpsFirst(profile->GetPrefs(), *https_first_);
    }
    if (fingerprinting_.has_value()) {
      cra::ApplyFingerprintingProtection(profile->GetPrefs(), *fingerprinting_);
    }
  }
  std::optional<bool> https_first_;
  std::optional<bool> fingerprinting_;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> manager_observation_{this};
  base::ScopedMultiSourceObservation<Profile, ProfileObserver> profiles_{this};
};

class HostedDNSChanges : public ProfileManagerObserver {
 public:
  void Set(ProfileManager* manager, CraHostedDNSObserver observer) {
    weak_.InvalidateWeakPtrs();
    pending_ = false;
    observer_ = nullptr;
    registrar_.reset();
    observed_manager_.Reset();
    if (!observer || !manager || !g_browser_process->local_state()) return;

    observed_manager_.Observe(manager);
    observer_ = observer;
    registrar_ = std::make_unique<PrefChangeRegistrar>();
    registrar_->Init(g_browser_process->local_state());
    for (const char* key : {cra::kDnsMode, cra::kDnsTemplates}) {
      registrar_->Add(key, base::BindRepeating(&HostedDNSChanges::Schedule, weak_.GetWeakPtr()));
    }
    Schedule();
  }

  void OnProfileManagerDestroying() override { Set(nullptr, nullptr); }

 private:
  void Schedule() {
    if (pending_) return;
    pending_ = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&HostedDNSChanges::Notify, weak_.GetWeakPtr()));
  }
  void Notify() {
    pending_ = false;
    if (observer_ && HostedProfileManager()) observer_();
  }

  bool pending_ = false;
  CraHostedDNSObserver observer_ = nullptr;
  std::unique_ptr<PrefChangeRegistrar> registrar_;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> observed_manager_{this};
  base::WeakPtrFactory<HostedDNSChanges> weak_{this};
};

class HostedProfileObserver : public ProfileManagerObserver {
 public:
  void Set(CraHostedProfileAdded observer) {
    observation_.Reset();
    callback_ = nullptr;
    auto* manager = HostedProfileManager();
    if (observer && manager) {
      callback_ = observer;
      observation_.Observe(manager);
    }
  }

  void OnProfileAdded(Profile* profile) override {
    auto* manager = HostedProfileManager();
    if (!manager || !profile->IsRegularProfile()) {
      return;
    }
    const auto& path = profile->GetPath();
    if (path != manager->user_data_dir().Append(L"Default") &&
        !IsAvailableNamedProfile(*manager, path)) {
      return;
    }
    callback_(path.value().c_str());
  }

  void OnProfileManagerDestroying() override {
    observation_.Reset();
    callback_ = nullptr;
  }

 private:
  CraHostedProfileAdded callback_ = nullptr;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> observation_{this};
};

bool IsHostedExtensionID(const char* value, size_t length) {
  return value && length == 32 &&
         std::ranges::all_of(std::string_view(value, length),
                             [](char ch) { return ch >= 'a' && ch <= 'p'; });
}

constexpr char kHostedExtensionSettings[] = "extensions.settings";

class HostedExtensionSettingsObserver : public ProfileManagerObserver,
                                        public ProfileObserver {
 public:
  void Set(CraHostedExtensionSettingsChanged callback) {
    weak_.InvalidateWeakPtrs();
    callback_ = callback;
    pending_ = false;
    if (!callback_) {
      profiles_.RemoveAllObservations();
      registrars_.clear();
      manager_.Reset();
      return;
    }
    if (auto* manager = HostedProfileManager(); manager && !manager_.IsObserving()) {
      manager_.Observe(manager);
      for (auto* profile : manager->GetLoadedProfiles()) {
        OnProfileAdded(profile);
      }
    }
  }

 private:
  void OnProfileAdded(Profile* profile) override {
    if (!profile->IsRegularProfile() || registrars_.contains(profile) ||
        !profile->GetPrefs()->FindPreference(kHostedExtensionSettings)) {
      return;
    }
    auto registrar = std::make_unique<PrefChangeRegistrar>();
    registrar->Init(profile->GetPrefs());
    registrar->Add(kHostedExtensionSettings,
                   base::BindRepeating(&HostedExtensionSettingsObserver::Schedule,
                                       base::Unretained(this)));
    registrars_.emplace(profile, std::move(registrar));
    profiles_.AddObservation(profile);
  }

  void OnProfileWillBeDestroyed(Profile* profile) override {
    registrars_.erase(profile);
    profiles_.RemoveObservation(profile);
  }

  void OnProfileManagerDestroying() override { Set(nullptr); }

  void Schedule() {
    if (pending_) {
      return;
    }
    // One original ExtensionStore reload after synchronous pref writes finish.
    pending_ = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&HostedExtensionSettingsObserver::Deliver,
                                  weak_.GetWeakPtr()));
  }

  void Deliver() {
    pending_ = false;
    if (callback_ && HostedProfileManager()) {
      callback_();
    }
  }

  CraHostedExtensionSettingsChanged callback_ = nullptr;
  bool pending_ = false;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver> manager_{this};
  base::ScopedMultiSourceObservation<Profile, ProfileObserver> profiles_{this};
  std::map<Profile*, std::unique_ptr<PrefChangeRegistrar>> registrars_;
  base::WeakPtrFactory<HostedExtensionSettingsObserver> weak_{this};
};

bool HasExistingProfileFiles(const base::FilePath& path) {
  const auto preferences = path.Append(chrome::kPreferencesFilename);
  base::FilePath canonical;
  return base::DirectoryExists(path) &&
         base::NormalizeFilePath(path, &canonical) &&
         base::FilePath::CompareEqualIgnoreCase(path.value(),
                                                canonical.value()) &&
         base::NormalizeFilePath(preferences, &canonical) &&
         base::FilePath::CompareEqualIgnoreCase(preferences.value(),
                                                canonical.value()) &&
         !base::DirectoryExists(preferences);
}

BrowserWindowInterface* FindOrCreateHost(Profile& profile) {
  BrowserWindowInterface* result = nullptr;
  GlobalBrowserCollection::GetInstance()->ForEach([&](BrowserWindowInterface* candidate) {
    if (candidate->GetProfile() != &profile || (!cra::IsHostedBrowser(*candidate) || cra::IsObservedStrayBrowser(*candidate)) ||
        candidate->IsDeleteScheduled() ||
        UnloadController::From(candidate)->is_attempting_to_close_browser()) {
      return true;
    }
    result = candidate;
    return false;
  });
  if (!result) result = cra::CreateObservedHostedBrowser(profile);
  if (result) cra::ObserveHostedTabStrip(*result);
  return result;
}

}  // namespace

struct CraHostedProfileLoad {
  CraHostedProfileLoad(base::FilePath path,
                       void* context,
                       CraHostedProfileLoaded callback);
  ~CraHostedProfileLoad();

  bool Start();

 private:
  void AfterDiskCheck(bool exists);
  void ProfileInitialized(Profile* profile);
  void Complete(bool ready);

  const base::FilePath path_;
  raw_ptr<void> context_;
  CraHostedProfileLoaded callback_;
  base::ScopedClosureRunner pending_;
  base::WeakPtrFactory<CraHostedProfileLoad> weak_factory_{this};
};

CraHostedProfileLoad::CraHostedProfileLoad(base::FilePath path,
                                          void* context,
                                          CraHostedProfileLoaded callback)
    : path_(std::move(path)), context_(context), callback_(callback) {}

CraHostedProfileLoad::~CraHostedProfileLoad() = default;

bool CraHostedProfileLoad::Start() {
  auto entry = PendingHostedProfiles().insert(path_);
  pending_ = base::ScopedClosureRunner(base::BindOnce(
      [](std::multiset<base::FilePath>::iterator entry) {
        PendingHostedProfiles().erase(entry);
      }, entry));
  return base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock()},
      base::BindOnce(&HasExistingProfileFiles, path_),
      base::BindOnce(&CraHostedProfileLoad::AfterDiskCheck,
                     weak_factory_.GetWeakPtr()));
}

void CraHostedProfileLoad::AfterDiskCheck(bool exists) {
  auto* manager = HostedProfileManager();
  if (!exists || !manager || !IsAvailableNamedProfile(*manager, path_)) {
    Complete(false);
    return;
  }

  // Once Chromium starts reading Preferences it may finish even if every
  // requesting tab closes. Keep this operation visible until that callback.
  manager->CreateProfileAsync(path_, base::BindOnce(
      [](base::ScopedClosureRunner pending, base::WeakPtr<CraHostedProfileLoad> request,
         Profile* profile) {
        pending.RunAndReset();
        if (request) {
          request->ProfileInitialized(profile);
        }
      }, std::move(pending_), weak_factory_.GetWeakPtr()));
}

void CraHostedProfileLoad::ProfileInitialized(Profile* profile) {
  auto* manager = HostedProfileManager();
  Complete(manager && profile && profile->IsRegularProfile() &&
           profile->GetPath() == path_ &&
           manager->GetProfileByPath(path_) == profile &&
           IsAvailableNamedProfile(*manager, path_));
}

void CraHostedProfileLoad::Complete(bool ready) {
  pending_.RunAndReset();
  auto callback = std::exchange(callback_, nullptr);
  void* context = context_.get();
  context_ = nullptr;
  if (callback) {
    callback(context, ready ? 1 : 0);
  }
}

CraHostedProfileLoad* __cdecl CraEnsureHostedProfileLoaded(
    const wchar_t* profile_folder,
    void* context,
    CraHostedProfileLoaded callback) {
  auto* manager = HostedProfileManager();
  if (!manager || !profile_folder || !callback ||
      !base::SequencedTaskRunner::HasCurrentDefault()) {
    return nullptr;
  }
  auto path = ProfilePath(*manager, profile_folder);
  if (!path || !IsAvailableNamedProfile(*manager, *path)) {
    return nullptr;
  }

  auto load =
      std::make_unique<CraHostedProfileLoad>(std::move(*path), context, callback);
  return load->Start() ? load.release() : nullptr;
}

void __cdecl CraReleaseHostedProfileLoad(CraHostedProfileLoad* load) {
  if (!load) {
    return;
  }
  CHECK_CURRENTLY_ON(content::BrowserThread::UI);
  delete load;
}

int __cdecl CraHostedProfileLoadState(const wchar_t* folder) {
  auto* manager = HostedProfileManager();
  if (!manager) {
    return 0;
  }
  if (LoadedHostedProfile(folder)) {
    return 2;
  }
  auto path = ProfilePath(*manager, folder);
  return path && PendingHostedProfiles().contains(*path) ? 1 : 0;
}

void __cdecl CraObserveHostedProfiles(CraHostedProfileAdded observer) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return;
  }
  static base::NoDestructor<HostedProfileObserver> observation;
  observation->Set(observer);
}

void __cdecl CraObserveHostedExtensionSettings(
    CraHostedExtensionSettingsChanged callback) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return;
  }
  static base::NoDestructor<HostedExtensionSettingsObserver> observation;
  observation->Set(callback);
}

int __cdecl CraSetHostedExtensionEnabled(const wchar_t* folder,
                                         const char* extension_id,
                                         size_t length, int enabled) {
  if (!IsHostedExtensionID(extension_id, length) || enabled < 0 || enabled > 1) {
    return 0;
  }
  std::string id(extension_id, length);
  Profile* profile = LoadedHostedProfile(folder);
  if (!profile || !profile->IsRegularProfile()) {
    return 0;
  }
  auto* system = extensions::ExtensionSystem::Get(profile);
  auto* policy = system ? system->management_policy() : nullptr;
  auto* registry = extensions::ExtensionRegistry::Get(profile);
  auto* registrar = extensions::ExtensionRegistrar::Get(profile);
  const auto* extension = registry ? registry->GetInstalledExtension(id) : nullptr;
  if (!extension || !registrar || !policy ||
      !policy->UserMayModifySettings(extension, nullptr)) {
    return 0;
  }

  const bool want_enabled = enabled != 0;
  if (registry->enabled_extensions().Contains(id) == want_enabled) {
    return 1;
  }
  if (want_enabled) {
    auto* prefs = extensions::ExtensionPrefs::Get(profile);
    // A switch may undo a user disable. Permission escalation, policy and
    // other Chromium disable reasons require their own normal UI flows.
    if (!prefs || policy->MustRemainDisabled(extension, nullptr) ||
        prefs->DidExtensionEscalatePermissions(id) ||
        prefs->GetDisableReasons(id) !=
            extensions::DisableReasonSet{extensions::disable_reason::DISABLE_USER_ACTION}) {
      return 0;
    }
    registrar->EnableExtension(id);
  } else {
    if (policy->MustRemainEnabled(extension, nullptr)) {
      return 0;
    }
    registrar->DisableExtension(id, {extensions::disable_reason::DISABLE_USER_ACTION});
  }
  return registry->enabled_extensions().Contains(id) == want_enabled;
}

int __cdecl CraUninstallHostedExtension(const wchar_t* folder,
                                        const char* extension_id,
                                        size_t length) {
  if (!IsHostedExtensionID(extension_id, length)) {
    return 0;
  }
  Profile* profile = LoadedHostedProfile(folder);
  if (!profile || !profile->IsRegularProfile()) {
    return 0;
  }
  const std::string id(extension_id, length);
  auto* registry = extensions::ExtensionRegistry::Get(profile);
  const auto* extension = registry ? registry->GetInstalledExtension(id) : nullptr;
  auto* system = extensions::ExtensionSystem::Get(profile);
  auto* policy = system ? system->management_policy() : nullptr;
  auto* registrar = extensions::ExtensionRegistrar::Get(profile);
  // Chromium CHECKs a missing extension. Keep the requested profile and its
  // management policy through the entire operation.
  if (!extension || !registrar || !policy ||
      !policy->UserMayModifySettings(extension, nullptr) ||
      policy->MustRemainInstalled(extension, nullptr)) {
    return 0;
  }
  std::u16string error;
  return registrar->UninstallExtension(
      id, extensions::UNINSTALL_REASON_USER_INITIATED, &error);
}

namespace {
using ExtensionAccess = extensions::PermissionsManager::UserSiteAccess;
constexpr std::pair<std::string_view, ExtensionAccess> kExtensionAccessChoices[] = {
    {"onClick", ExtensionAccess::kOnClick},
    {"onSite", ExtensionAccess::kOnSite},
    {"onAllSites", ExtensionAccess::kOnAllSites},
};

content::WebContents* LiveExtensionSite(CraWindowsPage* page) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || page->agent ||
      contents->GetController().GetPendingEntry() ||
      contents->GetBrowserContext()->IsOffTheRecord() ||
      !contents->GetLastCommittedURL().is_valid()) {
    return nullptr;
  }
  return contents;
}

const extensions::Extension* EnabledExtension(content::WebContents& contents,
                                              const char* id, size_t length) {
  if (!IsHostedExtensionID(id, length)) {
    return nullptr;
  }
  auto* registry = extensions::ExtensionRegistry::Get(contents.GetBrowserContext());
  return registry ? registry->enabled_extensions().GetByID(std::string(id, length))
                  : nullptr;
}
}  // namespace

int __cdecl CraVisitHostedExtensionSiteAccess(CraWindowsPage* page,
                                              const char* id, size_t length,
                                              void* context,
                                              CraHostedPreferenceVisit visit) {
  auto* contents = LiveExtensionSite(page);
  if (!contents || !visit) {
    return 0;
  }
  const auto* extension = EnabledExtension(*contents, id, length);
  auto* permissions = extensions::PermissionsManager::Get(contents->GetBrowserContext());
  if (!extension || !permissions) {
    return 0;
  }
  const GURL& url = contents->GetLastCommittedURL();
  if (!permissions->CanAffectExtension(*extension) &&
      !permissions->HasActiveTabAndCanAccess(*extension, url)) {
    return 0;
  }

  base::DictValue info;
  const url::Origin origin = url::Origin::Create(url);
  if (origin.opaque() || !permissions->CanUserSelectSiteAccess(
                             *extension, url, ExtensionAccess::kOnClick)) {
    info.Set("cantAccess", true);
  } else {
    const auto current = permissions->GetUserSiteAccess(*extension, url);
    base::ListValue enabled;
    for (const auto& [name, access] : kExtensionAccessChoices) {
      if (permissions->CanUserSelectSiteAccess(*extension, url, access)) {
        enabled.Append(name);
      }
      if (access == current) {
        info.Set("current", name);
      }
    }
    info.Set("site", base::UTF16ToUTF8(
                         url_formatter::IDNToUnicode(url_formatter::StripWWW(url.GetHost()))));
    info.Set("origin", origin.Serialize());
    info.Set("enabled", std::move(enabled));
  }
  auto json = base::WriteJson(info);
  if (!json) {
    return 0;
  }
  visit(context, json->data(), json->size());
  return 1;
}

int __cdecl CraSetHostedExtensionSiteAccess(CraWindowsPage* page,
                                             const char* id, size_t length,
                                             const char* choice,
                                             const char* expected_origin) {
  auto* contents = LiveExtensionSite(page);
  if (!contents || !choice || !expected_origin) {
    return 0;
  }
  const auto* extension = EnabledExtension(*contents, id, length);
  auto* context = contents->GetBrowserContext();
  auto* permissions = extensions::PermissionsManager::Get(context);
  const GURL& url = contents->GetLastCommittedURL();
  const url::Origin origin = url::Origin::Create(url);
  if (!extension || !permissions || origin.opaque() ||
      origin.Serialize() != expected_origin ||
      !permissions->CanAffectExtension(*extension)) {
    return 0;
  }
  for (const auto& [name, access] : kExtensionAccessChoices) {
    if (name == choice && permissions->CanUserSelectSiteAccess(*extension, url, access)) {
      extensions::SitePermissionsHelper(context).UpdateSiteAccess(
          *extension, contents, access, origin);
      return 1;
    }
  }
  return 0;
}

namespace {
bool IsExtensionActionItem(const extensions::Extension& extension,
                           const extensions::MenuItem& item) {
  const auto* info = extensions::ActionInfo::GetExtensionActionInfo(&extension);
  if (!info) {
    return false;
  }
  const auto& contexts = item.contexts();
  using Item = extensions::MenuItem;
  using Type = extensions::ActionInfo::Type;
  return contexts.Contains(Item::ALL) ||
         (contexts.Contains(Item::PAGE_ACTION) && info->type == Type::kPage) ||
         (contexts.Contains(Item::BROWSER_ACTION) && info->type == Type::kBrowser) ||
         (contexts.Contains(Item::ACTION) && info->type == Type::kAction);
}

std::string ExtensionActionItemID(const extensions::MenuItem& item) {
  return item.id().string_uid.empty() ? "n:" + base::NumberToString(item.id().uid)
                                     : "s:" + item.id().string_uid;
}

base::DictValue ExtensionActionRow(extensions::MenuItem& item,
                                   int navigation) {
  using Item = extensions::MenuItem;
  const char* kind = item.type() == Item::CHECKBOX ? "checkbox" :
                     item.type() == Item::RADIO ? "radio" :
                     item.type() == Item::SEPARATOR ? "separator" : "normal";
  base::ListValue children;
  for (const auto& child : item.children()) {
    if (child->visible()) {
      children.Append(ExtensionActionRow(*child, navigation));
    }
  }
  base::DictValue row;
  row.Set("id", ExtensionActionItemID(item));
  row.Set("title", item.title());
  row.Set("enabled", item.enabled());
  row.Set("checked", item.checked());
  row.Set("kind", kind);
  row.Set("children", std::move(children));
  row.Set("navigation", navigation);
  return row;
}

const extensions::MenuItem* FindEnabledExtensionAction(
    extensions::MenuItem& item, std::string_view id) {
  if (!item.visible() || !item.enabled()) {
    return nullptr;
  }
  if (item.children().empty() && item.type() != extensions::MenuItem::SEPARATOR &&
      ExtensionActionItemID(item) == id) {
    return &item;
  }
  for (const auto& child : item.children()) {
    if (const auto* match = FindEnabledExtensionAction(*child, id)) {
      return match;
    }
  }
  return nullptr;
}
}  // namespace

int __cdecl CraVisitHostedExtensionActionMenu(CraWindowsPage* page,
                                             const char* id,
                                             size_t length,
                                             void* context,
                                             CraHostedPreferenceVisit visit) {
  auto* contents = LiveExtensionSite(page);
  if (!contents || !visit) {
    return 0;
  }
  const auto* entry = contents->GetController().GetLastCommittedEntry();
  const auto* extension = EnabledExtension(*contents, id, length);
  auto* manager = extensions::MenuManager::Get(contents->GetBrowserContext());
  if (!entry || !extension || !manager) {
    return 0;
  }
  const auto* all = manager->MenuItems(extensions::MenuItem::ExtensionKey(extension->id()));
  if (!all) {
    return 0;
  }

  base::ListValue rows;
  for (const auto& item : *all) {
    if (item->visible() && IsExtensionActionItem(*extension, *item)) {
      rows.Append(ExtensionActionRow(*item, entry->GetUniqueID()));
    }
  }
  base::DictValue result;
  result.Set("rows", std::move(rows));
  auto json = base::WriteJson(result);
  if (!json) {
    return 0;
  }
  visit(context, json->data(), json->size());
  return 1;
}

int __cdecl CraRunHostedExtensionActionMenu(CraWindowsPage* page,
                                            const char* id,
                                            size_t length,
                                            const char* item_id,
                                            int navigation) {
  auto* contents = LiveExtensionSite(page);
  if (!contents || !item_id || !*item_id) {
    return 0;
  }
  const auto* entry = contents->GetController().GetLastCommittedEntry();
  const auto* extension = EnabledExtension(*contents, id, length);
  auto* browser_context = contents->GetBrowserContext();
  auto* manager = extensions::MenuManager::Get(browser_context);
  if (!entry || entry->GetUniqueID() != navigation || !extension || !manager) {
    return 0;
  }
  const auto* all = manager->MenuItems(extensions::MenuItem::ExtensionKey(extension->id()));
  if (!all) {
    return 0;
  }
  for (const auto& item : *all) {
    if (IsExtensionActionItem(*extension, *item)) {
      if (const auto* match = FindEnabledExtensionAction(*item, item_id)) {
        manager->ExecuteCommand(browser_context, contents, nullptr,
                                content::ContextMenuParams(), match->id());
        return 1;
      }
    }
  }
  return 0;
}

int __cdecl CraSetHostedPrivacySettings(int https_first, int fingerprinting) {
  auto* manager = HostedProfileManager();
  if (!manager || https_first < -1 || https_first > 1 || fingerprinting < -1 || fingerprinting > 1) {
    return 0;
  }
  static base::NoDestructor<HostedPrivacySettings> settings;
  settings->Update(*manager, https_first, fingerprinting);
  return 1;
}

Profile* cra::GetLoadedHostedProfile(const wchar_t* folder) {
  return LoadedHostedProfile(folder);
}

void __cdecl CraObserveHostedSecureDNS(CraHostedDNSObserver observer) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) return;
  static base::NoDestructor<HostedDNSChanges> changes;
  changes->Set(HostedProfileManager(), observer);
}

void __cdecl CraVisitHostedPageMenuString(int string_id, void* context, CraHostedMenuText reply) {
  if (!reply || !HostedProfileManager() || string_id < 0 || string_id > 2) {
    return;
  }
  auto title = cra::LocalizedPageMenuString(static_cast<cra::PageMenuString>(string_id));
  if (title) {
    reply(context, base::UTF16ToUTF8(*title).c_str());
  }
}

void __cdecl CraConfigureHostedPageMenu(const char* title, int background, CraHostedImageTitle image_title) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return;
  }
  auto& settings = MenuSettings();
  settings.tab_title = title ? base::UTF8ToUTF16(title) : u"Open Link in New Tab";
  settings.background = background != 0;
  settings.image_title = image_title;
}

int __cdecl CraVisitHostedSecureDNS(int templates, void* context, CraHostedPreferenceVisit visit) {
  if (!visit || !HostedProfileManager() || !g_browser_process->local_state()) return 0;
  auto value = cra::ReadSecureDNS(*g_browser_process->local_state(), templates ? cra::kDnsTemplates : cra::kDnsMode);
  if (!value) return 0;
  visit(context, value->data(), value->size());
  return 1;
}

int __cdecl CraHostedSecureDNSManaged() {
  return HostedProfileManager() && g_browser_process->local_state() &&
         cra::SecureDNSManaged(*g_browser_process->local_state());
}

int __cdecl CraSetHostedSecureDNS(const char* mode, const char* templates) {
  return mode && templates && HostedProfileManager() && g_browser_process->local_state() &&
         cra::WriteSecureDNS(*g_browser_process->local_state(), mode, templates);
}

void __cdecl CraSetDomainBlockingEnabled(int enabled) {
  cra_blocker::Enabled().store(enabled != 0);
}

void __cdecl CraSetDomainBlockingHosts(int paused, const char* hosts, size_t size) {
  if (size && !hosts) {
    return;
  }
  auto domains = std::make_unique<cra_blocker::DomainSet>();
  auto buffer = base::as_string_view(UNSAFE_BUFFERS(base::span(hosts, size)));
  while (!buffer.empty()) {
    const size_t end = buffer.find('\0');
    if (end == std::string_view::npos) {
      return;
    }
    auto line = buffer.substr(0, end);
    if (paused) {
      domains->emplace(line);
    } else {
      cra_blocker::AddListLine(*domains, line);
    }
    buffer.remove_prefix(end + 1);
  }
  if (paused) {
    cra_blocker::SetPausedHosts(std::move(*domains));
  } else {
    cra_blocker::Publish(domains.release());
  }
}

void __cdecl CraVisitHostedLinkHandlers(const wchar_t* folder, void* context, CraHostedPreferenceVisit reply) {
  if (!reply) {
    return;
  }
  base::ListValue rows;
  cra::VisitProtocolHandlerSites(LoadedHostedProfile(folder), [&](const auto& handler, bool is_default, bool blocked) {
    base::DictValue row;
    row.Set("scheme", handler.protocol());
    row.Set("url", handler.url().spec());
    row.Set("host", std::string(handler.url().host()));
    row.Set("isDefault", is_default);
    row.Set("blocked", blocked);
    rows.Append(std::move(row));
  });
  auto json = base::WriteJson(rows).value_or("[]");
  reply(context, json.data(), json.size());
}

int __cdecl CraRemoveHostedLinkHandler(const wchar_t* folder, const char* scheme, const char* url, int blocked) {
  return scheme && url && cra::RemoveProtocolHandlerSite(LoadedHostedProfile(folder), scheme, url, blocked != 0);
}

void __cdecl CraSearchHostedHistory(const wchar_t* folder, const char* text,
                                    int max_count, void* context, CraHostedPreferenceVisit reply) {
  if (!reply) {
    return;
  }
  cra::SearchHistoryRows(LoadedHostedProfile(folder), base::UTF8ToUTF16(text ? text : ""),
                         max_count > 0 ? static_cast<size_t>(max_count) : 0,
                         base::BindOnce([](void* context, CraHostedPreferenceVisit reply, history::URLRows rows) {
    base::ListValue results;
    for (const auto& row : rows) {
      base::DictValue item;
      item.Set("url", row.url().spec());
      item.Set("title", base::UTF16ToUTF8(row.title()));
      item.Set("visitCount", row.visit_count());
      item.Set("typedCount", row.typed_count());
      item.Set("lastVisit", row.last_visit().InSecondsFSinceUnixEpoch());
      results.Append(std::move(item));
    }
    std::string json = base::WriteJson(results).value_or("[]");
    reply(context, json.data(), json.size());
  }, context, reply));
}

int __cdecl CraDeleteHostedHistoryURL(const wchar_t* folder, const char* url) {
  return url && cra::DeleteHistoryPage(LoadedHostedProfile(folder), GURL(url));
}

int __cdecl CraVisitHostedProfilePreference(const wchar_t* folder,
                                            const char* name,
                                            void* context,
                                            CraHostedPreferenceVisit visit) {
  auto* profile = LoadedHostedProfile(folder);
  if (!profile || !name || !visit) {
    return 0;
  }
  auto json = cra::ReadPreferenceJSON(*profile->GetPrefs(), name);
  if (!json) {
    return 0;
  }
  visit(context, json->data(), json->size());
  return 1;
}

int __cdecl CraUpdateHostedProfilePreference(const wchar_t* folder,
                                             const char* name,
                                             const char* json) {
  auto* profile = LoadedHostedProfile(folder);
  return profile && name &&
         cra::UpdatePreferenceJSON(*profile->GetPrefs(), name,
                                   json ? std::optional<std::string_view>(json) : std::nullopt);
}

bool cra::AdoptHostedTab(content::WebContents& page,
                         content::WebContents* opener,
                         const GURL& target,
                         bool background,
                         CraHostedTabRoute route,
                         CraHostedTabAdopter adopter) {
  auto* profile = Profile::FromBrowserContext(page.GetBrowserContext());
  if (page.IsBeingDestroyed() || FindHostedPage(&page) || !profile ||
      !target.is_valid() || target.SchemeIs("cra")) {
    return false;
  }
  auto* original = profile->GetOriginalProfile();
  if (profile->IsOffTheRecord() &&
      original->GetPrimaryOTRProfile(/*create_if_needed=*/false) != profile) {
    return false;
  }
  const auto folder = original->GetPath().BaseName().value();
  // Only the omitted request selects Default; explicit names are validated
  // by the named-profile path. Keep the original folder for the Swift caller.
  if (LoadedHostedProfile(folder == L"Default" ? nullptr : folder.c_str()) != original) {
    return false;
  }
  if (!page.GetUserData(views::CraHostedPageKey())) {
    page.SetUserData(views::CraHostedPageKey(), std::make_unique<base::SupportsUserData::Data>());
  }
  auto handle = std::make_unique<CraWindowsPage>(&page);
  auto* from = FindHostedPage(opener);
  if (!adopter(handle.get(), from, target.spec().c_str(), folder.c_str(),
               profile->IsOffTheRecord(), background, route)) {
    return false;
  }
  auto* adopted = handle.release();
  if (adopted->contents) {
    cra::InstallHostedDocumentStart(*adopted->contents);
    if (cra::g_hosted_website_color_scheme) {
      adopted->contents->NotifyPreferencesChanged();
    }
    adopted->AnnounceAdoptedState();
  }
  return true;
}

CraWindowsPage* __cdecl CraCreateHostedWebContents(const wchar_t* profile_folder,
                                                  int off_the_record) {
  auto* profile = LoadedHostedProfile(profile_folder);
  if (!profile) {
    return nullptr;
  }
  if (off_the_record) {
    auto* original = profile;
    profile = original->GetPrimaryOTRProfile(/*create_if_needed=*/true);
    if (!profile || !profile->IsOffTheRecord() ||
        profile->GetOriginalProfile() != original) {
      return nullptr;
    }
  }
  auto* host = FindOrCreateHost(*profile);
  if (!host || !cra::IsHostedBrowser(*host)) {
    return nullptr;
  }

  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  auto page = content::WebContents::Create(params);
  page->SetUserData(views::CraHostedPageKey(), std::make_unique<base::SupportsUserData::Data>());
  if (cra::g_hosted_website_color_scheme) {
    page->NotifyPreferencesChanged();
  }
  cra::InstallHostedDocumentStart(*page);
  auto handle = std::make_unique<CraWindowsPage>(page.get());
  host->GetTabStripModel()->AppendWebContents(std::move(page), /*foreground=*/false);
  return handle->contents ? handle.release() : nullptr;
}

CraWindowsPage* __cdecl CraCreateHostedWindowlessPage(const wchar_t* profile_folder) {
  auto* profile = LoadedHostedProfile(profile_folder);
  if (!profile) {
    return nullptr;
  }
  return new CraWindowsPage(std::make_unique<cra::HostedWindowlessPage>(*profile));
}

int __cdecl CraObserveHostedWindowlessPageProtocol(
    CraWindowsPage* page, void* context, CraHostedWindowlessMessage callback) {
  return CraGetHostedWebContents(page) && page->agent &&
         page->agent->ObserveProtocol(context, callback);
}

int __cdecl CraSendHostedWindowlessPageProtocol(
    CraWindowsPage* page, int id, const char* method, const char* params, size_t size) {
  return CraGetHostedWebContents(page) && page->agent &&
         page->agent->SendProtocol(id, method, params, size);
}

void* __cdecl CraGetHostedWebContents(CraWindowsPage* page) {
  return page && content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)
             ? page->contents.get()
             : nullptr;
}

int __cdecl CraRunHostedDevTools(CraWindowsPage* page, int operation,
                                const char* action) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || page->agent) {
    return 0;
  }
  auto* tools = DevToolsWindow::GetInstanceForInspectedWebContents(contents);
  if (operation == CraDevToolsQuery) {
    return tools != nullptr;
  }
  if (operation == CraDevToolsClose) {
    if (tools) {
      static_cast<DevToolsUIBindings::Delegate*>(tools)->CloseWindow();
    }
    return tools != nullptr;
  }
  if (operation == CraDevToolsShow || (operation == CraDevToolsApply && tools)) {
    auto* frame = contents->GetPrimaryMainFrame();
    if (frame && frame->IsActive() && frame->IsRenderFrameLive()) {
      DevToolsWindow::OpenDevToolsWindow(
          contents, cra::PageDevToolsAction(action ? action : ""),
          DevToolsOpenedByAction::kUnknown);
      return DevToolsWindow::GetInstanceForInspectedWebContents(contents) != nullptr;
    }
  }
  return 0;
}

int __cdecl CraHostedIsCapturingUserMedia(CraWindowsPage* page) {
  return CraGetHostedWebContents(page) && page->IsCapturingUserMedia();
}

int __cdecl CraRunHostedChromeCommand(CraWindowsPage* page, const char* name,
                                     size_t name_length) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || !name) {
    return 0;
  }
  auto* host =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents);
  if (!host || !cra::IsHostedBrowser(*host) || host->IsDeleteScheduled()) {
    return 0;
  }
  auto* tabs = host->GetTabStripModel();
  const int index = tabs->GetIndexOfWebContents(contents);
  if (index == TabStripModel::kNoTab) {
    return 0;
  }
  return cra::RunChromeCommand(*host, std::string_view(name, name_length), [&] {
    if (tabs->active_index() != index) {
      tabs->ActivateTabAt(index);
    }
  });
}

int __cdecl CraFindHostedText(CraWindowsPage* page, const uint16_t* text,
                              size_t length, int forward, int match_case,
                              const char* generation, int quote, void* context,
                              CraHostedFindResult callback) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || !generation || !callback ||
      (!text && length)) {
    return 0;
  }
  const auto uuid = base::Uuid::ParseCaseInsensitive(generation);
  auto* helper = find_in_page::FindTabHelper::FromWebContents(contents);
  if (!uuid.is_valid() || !helper) {
    return 0;
  }
  if (!page->find_helper) {
    helper->AddObserver(page);
    page->find_helper = helper;
  }
  page->find_context = context;
  page->find_callback = callback;
  // SAFETY: the Swift caller borrows length UTF-16 code units for this call.
  const auto units = UNSAFE_BUFFERS(base::span(text, length));
  const std::u16string query(units.begin(), units.end());
  page->find_session.Start(*helper, query, forward, match_case, uuid, quote);
  return 1;
}

void __cdecl CraStopHostedFind(CraWindowsPage* page, int clear_selection) {
  if (CraGetHostedWebContents(page)) {
    page->find_callback = nullptr;
    page->find_session.Stop(page->find_helper, clear_selection);
  }
}

int __cdecl CraReadHostedSSLStatus(CraWindowsPage* page,
                                  int* secure_connection,
                                  uint32_t* cert_status,
                                  uint32_t* content_status,
                                  void* context,
                                  CraHostedCertificate certificate) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || !secure_connection || !cert_status || !content_status) {
    return 0;
  }
  auto* entry = contents->GetController().GetLastCommittedEntry();
  if (!entry || entry->IsInitialEntry()) {
    return 0;
  }
  const auto& ssl = entry->GetSSL();
  *secure_connection = ssl.certificate ? 1 : 0;
  *cert_status = ssl.cert_status;
  *content_status = static_cast<uint32_t>(ssl.content_status);
  auto chain = ssl.certificate;
  if (certificate && chain) {
    auto send_der = [&](const CRYPTO_BUFFER* buffer) {
      const auto bytes = net::x509_util::CryptoBufferAsSpan(buffer);
      certificate(context, bytes.data(), bytes.size());
    };
    send_der(chain->cert_buffer());
    for (const auto& issuer : chain->intermediate_buffers()) {
      send_der(issuer.get());
    }
  }
  return 1;
}

int __cdecl CraNavigateHostedWebContents(CraWindowsPage* page,
                                          enum CraPageNavigation action,
                                          const char* utf8_url) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || browser_shutdown::IsTryingToQuit() || browser_shutdown::HasShutdownStarted()) {
    return 0;
  }
  auto& navigation = contents->GetController();
  switch (action) {
    case CraPageLoad: {
      GURL target(utf8_url ? utf8_url : "");
      if (!target.is_valid() ||
          (page->agent && !target.SchemeIsHTTPOrHTTPS() && !target.IsAboutBlank())) {
        return 0;
      }
      content::NavigationController::LoadURLParams params(target);
      params.transition_type = ui::PAGE_TRANSITION_TYPED;
      return !!navigation.LoadURLWithParams(params);
    }
    case CraPageGoBack:
      if (!navigation.CanGoBack()) {
        return 0;
      }
      navigation.GoBack();
      return 1;
    case CraPageGoForward:
      if (!navigation.CanGoForward()) {
        return 0;
      }
      navigation.GoForward();
      return 1;
    case CraPageReload:
      navigation.Reload(content::ReloadType::NORMAL, true);
      return 1;
    case CraPageReloadIgnoringCache:
      navigation.Reload(content::ReloadType::BYPASSING_CACHE, true);
      return 1;
    case CraPageStop:
      contents->Stop();
      return 1;
  }
  return 0;
}

int __cdecl CraHostedPageScrollbarWidth() {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    return 0;
  }
  const auto* theme = ui::NativeTheme::GetInstanceForWeb();
  if (!theme || theme->use_overlay_scrollbar()) {
    return 0;
  }
  // Blink's Windows scrollbar uses this same web theme metric in DIPs.
  return theme->GetPartSize(ui::NativeTheme::kScrollbarVerticalTrack,
                            ui::NativeTheme::kNormal,
                            ui::NativeTheme::ScrollbarTrackExtraParams{})
      .width();
}

void __cdecl CraProbeHostedPageBackgroundColor(CraWindowsPage* page,
                                                int dark_canvas) {
  if (page && content::BrowserThread::CurrentlyOn(content::BrowserThread::UI)) {
    page->ProbeBackgroundColor(dark_canvas != 0);
  }
}

int __cdecl CraHostedPopupSiteSetting(CraWindowsPage* page, int permission) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || page->agent ||
      permission < -1 || permission > 1) {
    return 0;
  }
  const auto& committed = contents->GetLastCommittedURL();
  if (!committed.SchemeIsHTTPOrHTTPS() ||
      !url::Origin::Create(committed).IsSameOriginWith(contents->GetVisibleURL())) {
    return 0;
  }
  auto* settings =
      HostContentSettingsMapFactory::GetForProfile(contents->GetBrowserContext());
  if (!settings) {
    return 0;
  }
  if (permission >= 0) {
    settings->SetContentSettingDefaultScope(
        committed, committed, ContentSettingsType::POPUPS,
        permission ? CONTENT_SETTING_ALLOW : CONTENT_SETTING_DEFAULT);
  }
  return settings->GetContentSetting(committed, committed,
                                     ContentSettingsType::POPUPS) ==
         CONTENT_SETTING_ALLOW;
}

int __cdecl CraVisitHostedBlockedPopups(CraWindowsPage* page, void* context,
                                         CraHostedBlockedPopupVisit visit) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() || page->agent || !visit) {
    return 0;
  }
  auto* blocker = blocked_content::PopupBlockerTabHelper::FromWebContents(contents);
  if (!blocker) {
    return 0;
  }
  for (const auto& [id, url] : blocker->GetBlockedPopupRequests()) {
    visit(context, id, url.spec().c_str());
  }
  return 1;
}

int __cdecl CraObserveHostedWebContents(CraWindowsPage* page,
                                         void* context,
                                         CraPageObserver callback) {
  if (!page || !content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      (callback && !page->contents)) {
    return 0;
  }
  page->SetObserver(context, callback);
  if (callback && !page->agent) {
    blocked_content::PopupBlockerTabHelper::SetCraListChangedCallback(
        base::BindRepeating([](content::WebContents* contents) {
          if (auto* page = FindHostedPage(contents)) {
            page->ReportBlockedPopups();
          }
        }));
    page->ReportBlockedPopups();
  }
  return 1;
}

int __cdecl CraSetHostedPageLinkDropHandler(CraWindowsPage* page,
                                            void* context,
                                            CraPageLinkDrop callback) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed()) {
    return 0;
  }
  if (!callback) {
    content::SetCraApprovedLinkDropHandler(contents, {});
    return 1;
  }
  content::SetCraApprovedLinkDropHandler(contents, base::BindRepeating(
      [](void* context, CraPageLinkDrop callback, const GURL& url,
         const std::u16string& title, const gfx::PointF& point) {
        const std::string title_utf8 = base::UTF16ToUTF8(title);
        return callback(context, url.spec().c_str(), title_utf8.c_str(),
                        point.x(), point.y()) != 0;
      }, context, callback));
  return 1;
}

void __cdecl CraEndHostedIncognitoSession() {
  if (content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) &&
      cra::g_extra_parts_factory && !browser_shutdown::HasShutdownStarted()) {
    cra::EndHostedIncognitoSession();
  }
}

void __cdecl CraCloseHostedWebContents(CraWindowsPage* page) {
  auto* contents = static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents) {
    return;
  }
  if (page->agent) {
    page->agent->RequestClose();
    return;
  }
  if (auto* host = GlobalBrowserCollection::GetInstance()->FindBrowserWithTab(contents)) {
    chrome::CloseWebContents(host, contents, /*add_to_history=*/true);
  }
}

void __cdecl CraRequestHostedVideoPictureInPicture(CraWindowsPage* page,
                                                   int automatic) {
  if (CraGetHostedWebContents(page)) {
    page->RequestVideoPictureInPicture(automatic != 0);
  }
}

void __cdecl CraCloseHostedVideoPictureInPicture(CraWindowsPage* page,
                                                 int pause_video) {
  auto* contents =
      static_cast<content::WebContents*>(CraGetHostedWebContents(page));
  if (!contents || contents->IsBeingDestroyed() ||
      browser_shutdown::IsTryingToQuit() ||
      browser_shutdown::HasShutdownStarted()) {
    return;
  }
  page->CancelVideoPictureInPictureRequest();
  if (!contents->HasPictureInPictureVideo()) {
    return;
  }
  auto* controller = content::PictureInPictureWindowController::
      GetOrCreateVideoPictureInPictureController(contents);
  controller->Close(pause_video != 0);
}

void __cdecl CraReleaseHostedWebContents(CraWindowsPage* page) {
  delete page;
}

int __cdecl CraHostedMediaIsPlaying(void) {
  if (!content::BrowserThread::CurrentlyOn(content::BrowserThread::UI) ||
      !cra::g_extra_parts_factory || browser_shutdown::HasShutdownStarted()) {
    return -1;
  }
  auto* browsers = GlobalBrowserCollection::GetInstance();
  if (!browsers) {
    return -1;
  }
  bool playing = false;
  browsers->ForEach([&](BrowserWindowInterface* browser) {
    if (!cra::IsHostedBrowser(*browser)) {
      return true;
    }
    auto* tabs = browser->GetTabStripModel();
    for (int index = 0; index < tabs->count(); ++index) {
      auto* contents = tabs->GetWebContentsAt(index);
      if (!contents->GetUserData(views::CraHostedPageKey())) {
        continue;
      }
      if (contents->IsCurrentlyAudible()) {
        playing = true;
        return false;
      }
      if (auto* session = content::MediaSession::GetIfExists(contents)) {
        auto info = session->GetMediaSessionInfoSync();
        if (info && info->playback_state == media_session::mojom::MediaPlaybackState::kPlaying) {
          playing = true;
          return false;
        }
      }
    }
    return true;
  });
  return playing ? 1 : 0;
}
