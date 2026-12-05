#ifndef CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_
#define CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraWindowsPage CraWindowsPage;

enum CraHostedTabRoute {
  CraHostedPopup = 0,
  CraHostedExtensionTab = 1,
  CraHostedStrayTab = 2,
};

// Called after Chromium returns from the tab insertion stack. All arguments
// are borrowed until the callback returns; only a successful callback takes
// ownership of the handle. The underlying tab stays in its original strip.
typedef int(__cdecl* CraHostedTabAdopter)(CraWindowsPage* page,
                                         CraWindowsPage* opener,
                                         const char* url,
                                         const wchar_t* original_profile,
                                         int off_the_record,
                                         int background,
                                         int route);
__declspec(dllexport) int __cdecl CraConfigureHostedTabAdoption(CraHostedTabAdopter adopter);

typedef struct CraHostedProfileLoad CraHostedProfileLoad;
typedef void(__cdecl* CraHostedProfileLoaded)(void* context, int loaded);

// Loads an existing named profile's regular instance on Chromium's UI
// sequence. NULL means the request was refused. Completion is asynchronous,
// including for an already-loaded profile, and reports 1 only when that exact
// profile is ready. The application owns context through request release.
__declspec(dllexport) CraHostedProfileLoad* __cdecl CraEnsureHostedProfileLoaded(
    const wchar_t* profile_folder,
    void* context,
    CraHostedProfileLoaded callback);

// Releases this request on Chromium's UI sequence and suppresses its pending
// callback. Chromium may finish a shared profile load for its other callers.
__declspec(dllexport) void __cdecl CraReleaseHostedProfileLoad(
    CraHostedProfileLoad* load);

// 0 absent, 1 loading, 2 ready. Querying does not create a profile.
__declspec(dllexport) int __cdecl CraHostedProfileLoadState(const wchar_t* folder);
typedef void(__cdecl* CraHostedProfileAdded)(const wchar_t* path);
__declspec(dllexport) void __cdecl CraObserveHostedProfiles(CraHostedProfileAdded observer);

// Observe the live extension preference of loaded regular profiles. Call on
// Chromium's UI sequence; a null callback unregisters.
typedef void(__cdecl* CraHostedExtensionSettingsChanged)(void);
__declspec(dllexport) void __cdecl CraObserveHostedExtensionSettings(
    CraHostedExtensionSettingsChanged callback);

// Applies a user-controlled extension switch in an already loaded profile.
__declspec(dllexport) int __cdecl CraSetHostedExtensionEnabled(
    const wchar_t* folder, const char* extension_id, size_t length, int enabled);

// Removes an installed extension from the specified loaded regular profile.
__declspec(dllexport) int __cdecl CraUninstallHostedExtension(
    const wchar_t* folder, const char* extension_id, size_t length);

// -1 leaves a choice unchanged. Choices apply to current and future profiles,
// including their off-the-record instances. Call on Chromium's UI thread.
__declspec(dllexport) int __cdecl CraSetHostedPrivacySettings(int https_first,
                                                              int fingerprinting);

// Read and update a loaded regular profile from the browser UI thread. JSON
// is UTF-8 and is borrowed only during the synchronous visit.
typedef void(__cdecl* CraHostedPreferenceVisit)(void*, const char*, size_t);
// Menu strings are UTF-8 and borrowed only during synchronous UI-thread calls.
typedef void(__cdecl* CraHostedMenuText)(void* context, const char* text);
typedef void(__cdecl* CraHostedImageTitle)(const char* lens, void* context, CraHostedMenuText reply);
__declspec(dllexport) void __cdecl CraVisitHostedPageMenuString(int string_id, void* context, CraHostedMenuText reply);
__declspec(dllexport) void __cdecl CraConfigureHostedPageMenu(const char* title, int background, CraHostedImageTitle image_title);

// Chromium Local State on the browser UI sequence. A null observer unregisters.
typedef void(__cdecl* CraHostedDNSObserver)(void);
__declspec(dllexport) void __cdecl CraObserveHostedSecureDNS(CraHostedDNSObserver observer);
__declspec(dllexport) int __cdecl CraVisitHostedSecureDNS(int templates, void* context, CraHostedPreferenceVisit visit);
__declspec(dllexport) int __cdecl CraHostedSecureDNSManaged(void);
__declspec(dllexport) int __cdecl CraSetHostedSecureDNS(const char* mode, const char* templates);

// Thread-safe fallback domain list used by Cra while Chromium installs network rules.
// The buffer contains consecutive UTF-8 strings, each terminated by a NUL.
__declspec(dllexport) void __cdecl CraSetDomainBlockingEnabled(int enabled);
__declspec(dllexport) void __cdecl CraSetDomainBlockingHosts(int paused, const char* hosts, size_t size);

// The real protocol registry of a loaded profile, shared with Mac Settings > Links.
__declspec(dllexport) void __cdecl CraVisitHostedLinkHandlers(const wchar_t* folder, void* context,
                                                             CraHostedPreferenceVisit reply);
__declspec(dllexport) int __cdecl CraRemoveHostedLinkHandler(const wchar_t* folder, const char* scheme,
                                                            const char* url, int blocked);

// Query Cra's shared HistoryDBTask. Results JSON is borrowed for the single UI reply.
__declspec(dllexport) void __cdecl CraSearchHostedHistory(const wchar_t* folder, const char* text,
                                                         int max_count, void* context, CraHostedPreferenceVisit reply);

// Schedules removal of one URL in the named regular loaded profile. Returns
// 1 only when the history service accepted the request on the browser UI thread.
__declspec(dllexport) int __cdecl CraDeleteHostedHistoryURL(
    const wchar_t* folder, const char* url);

__declspec(dllexport) int __cdecl CraVisitHostedProfilePreference(
    const wchar_t* folder, const char* name, void* context, CraHostedPreferenceVisit visit);
__declspec(dllexport) int __cdecl CraUpdateHostedProfilePreference(
    const wchar_t* folder, const char* name, const char* json_or_null_to_reset);

// Runs on Chromium's UI thread after the hosted engine reports ready. The
// caller supplies a loaded profile's directory name, or NULL for Default.
// A missing profile fails without opening a page in another profile.
__declspec(dllexport) CraWindowsPage* __cdecl CraCreateHostedWebContents(
    const wchar_t* profile_folder,
    int off_the_record);

// Owns a read-only WebContents outside the Browser tab strip in the loaded
// regular profile. It has no viewport and rejects unsolicited UI and downloads.
__declspec(dllexport) CraWindowsPage* __cdecl CraCreateHostedWindowlessPage(
    const wchar_t* profile_folder);
typedef void(__cdecl* CraHostedWindowlessMessage)(void* context, const char* json);
__declspec(dllexport) int __cdecl CraObserveHostedWindowlessPageProtocol(
    CraWindowsPage* page,
    void* context,
    CraHostedWindowlessMessage callback);
__declspec(dllexport) int __cdecl CraSendHostedWindowlessPageProtocol(
    CraWindowsPage* page,
    int id,
    const char* method,
    const char* params,
    size_t size);

__declspec(dllexport) void __cdecl CraEndHostedIncognitoSession(void);

// A borrowed WebContents for immediate UI-thread use. The tab strip owns the
// page. This returns NULL if it has closed, including during engine shutdown.
__declspec(dllexport) void* __cdecl CraGetHostedWebContents(CraWindowsPage* page);

// Observes Chromium's camera and microphone indicator without requesting access.
__declspec(dllexport) int __cdecl CraHostedIsCapturingUserMedia(CraWindowsPage* page);

enum CraHostedDevToolsOperation {
  CraDevToolsQuery, CraDevToolsShow, CraDevToolsClose, CraDevToolsApply
};
// Reads or changes Chrome's site access for the current page's regular
// profile. A change must match the origin returned by the read.
__declspec(dllexport) int __cdecl CraVisitHostedExtensionActionMenu(
    CraWindowsPage* page, const char* id, size_t length,
    void* context, CraHostedPreferenceVisit visit);
__declspec(dllexport) int __cdecl CraRunHostedExtensionActionMenu(
    CraWindowsPage* page, const char* id, size_t length,
    const char* item_id, int navigation);
__declspec(dllexport) int __cdecl CraVisitHostedExtensionSiteAccess(
    CraWindowsPage* page, const char* id, size_t length, void* context,
    CraHostedPreferenceVisit visit);
__declspec(dllexport) int __cdecl CraSetHostedExtensionSiteAccess(
    CraWindowsPage* page, const char* id, size_t length, const char* choice,
    const char* expected_origin);

// Runs only against the live inspected page. No remote debugging transport.
__declspec(dllexport) int __cdecl CraRunHostedDevTools(
    CraWindowsPage* page, int operation, const char* action);

// Runs a supported Chrome command for this live page on the browser UI thread.
__declspec(dllexport) int __cdecl CraRunHostedChromeCommand(
    CraWindowsPage* page, const char* name, size_t name_length);

// Search an attached page with Chrome's FindTabHelper. The UUID and text are
// borrowed during this call, and the result UUID during the reply.
typedef void(__cdecl* CraHostedFindResult)(void* context, const char* generation,
                                          int quote, int count, int active,
                                          int request_id, int final_update);
__declspec(dllexport) int __cdecl CraFindHostedText(
    CraWindowsPage* page, const uint16_t* text, size_t length, int forward,
    int match_case, const char* generation, int quote, void* context,
    CraHostedFindResult callback);
__declspec(dllexport) void __cdecl CraStopHostedFind(CraWindowsPage* page,
                                                     int clear_selection);

// Read the last committed entry's SSL state on Chromium's UI thread.
// Certificate bytes are borrowed only during the callback, with the leaf first.
typedef void(__cdecl* CraHostedCertificate)(void* context,
                                          const uint8_t* der,
                                          size_t length);
__declspec(dllexport) int __cdecl CraReadHostedSSLStatus(
    CraWindowsPage* page,
    int* secure_connection,
    uint32_t* cert_status,
    uint32_t* content_status,
    void* context,
    CraHostedCertificate certificate);

enum CraPageNavigation {
  CraPageLoad,
  CraPageGoBack,
  CraPageGoForward,
  CraPageReload,
  CraPageReloadIgnoringCache,
  CraPageStop,
};

// `utf8_url` is used for CraPageLoad. Returns 1 when Chromium accepted the
// requested action. The page's renderer may finish or fail asynchronously.
__declspec(dllexport) int __cdecl CraNavigateHostedWebContents(
    CraWindowsPage* page,
    enum CraPageNavigation action,
    const char* utf8_url);

enum CraPageEvent {
  CraPageNavigationStarted = 1,
  CraPageLoadingStarted = 2,
  CraPageCommitted = 3,
  CraPageTitleChanged = 4,
  CraPageLoadingStopped = 5,
  CraPageLoadFinished = 6,
  CraPageLoadFailed = 7,
  CraPageClosed = 8,
  CraPageVideoPictureInPictureChanged = 9,
  CraPageAudibleChanged = 10,
  CraPageSoundPlayingChanged = 11,
  CraPageLinkWindowRequested = 12,
  CraPageExclusiveAccessChanged = 13,
  CraPageFullscreenChanged = 14,
  CraPageNewTabRequested = 15,  // status = open in background
  CraPageMediaCaptureChanged = 16,  // status = capturing camera or microphone
  CraPageDevToolsChanged = 17,      // status = visible undocked frontend
  CraPageBackgroundColorChanged = 18,  // status = 0xRRGGBB, or -1 if unknown
  CraPageBlockedPopupsChanged = 19,
};

enum CraHostedLinkWindow {
  CraHostedLinkNewWindow = 0,
  CraHostedLinkIncognitoWindow = 1,
  CraHostedLinkLittleWindow = 2,
};

enum CraPageVideoPictureInPictureState {
  CraVideoPictureInPictureClosed = 0,
  CraVideoPictureInPicturePaused = 1,
  CraVideoPictureInPicturePlaying = 2,
};

// Strings are nullable and valid only during the callback. Status is the HTTP
// status, Chromium net error, video Picture in Picture state, audio flag, or link window.
// For exclusive access, the low bit is force-update and the remaining bits
// hold the Chromium ExclusiveAccessBubbleType.
typedef void(__cdecl* CraPageObserver)(void* context,
                                     int event,
                                     const char* url_utf8,
                                     const char* title_utf8,
                                     int can_back,
                                     int can_forward,
                                     int status);

// Installs or clears an observer on Chromium's UI thread. A replacement or
// release drops queued notifications for the old observer. The caller owns
// context and keeps it live until it clears the observer or releases the page.
__declspec(dllexport) int __cdecl CraObserveHostedWebContents(
    CraWindowsPage* page,
    void* context,
    CraPageObserver callback);

// Sets the fallback before the renderer paints and asks the primary page
// for its current reported color. The fallback is not itself a page report.
__declspec(dllexport) void __cdecl CraProbeHostedPageBackgroundColor(
    CraWindowsPage* page, int dark_canvas);

// The default Chromium classic scrollbar width in DIPs, or zero for overlay.
__declspec(dllexport) int __cdecl CraHostedPageScrollbarWidth(void);

// Read the live page's popup permission (-1), reset its exception (0), or
// allow popups for that site (1). Returns the effective permission afterward.
__declspec(dllexport) int __cdecl CraHostedPopupSiteSetting(
    CraWindowsPage* page, int permission);

// Synchronously visits the current blocked list on Chromium's UI thread.
// Each URL is borrowed only until the visitor returns.
typedef void(__cdecl* CraHostedBlockedPopupVisit)(void*, int, const char*);
__declspec(dllexport) int __cdecl CraVisitHostedBlockedPopups(
    CraWindowsPage* page, void* context, CraHostedBlockedPopupVisit visit);

// Only a Chromium-approved HTTP(S) drop. Coordinates are in page DIPs from
// the top left. The callback must defer mutations to the browser or its views.
typedef int(__cdecl* CraPageLinkDrop)(void* context,
                                    const char* url_utf8,
                                    const char* title_utf8,
                                    float x,
                                    float y);
__declspec(dllexport) int __cdecl CraSetHostedPageLinkDropHandler(
    CraWindowsPage* page,
    void* context,
    CraPageLinkDrop callback);

// Requests a normal Chromium tab close, including any beforeunload prompt.
__declspec(dllexport) void __cdecl CraCloseHostedWebContents(CraWindowsPage* page);

// Requests video Picture in Picture for the current live document. Automatic
// requests require audible, playing video. Call on Chromium's UI thread.
__declspec(dllexport) void __cdecl CraRequestHostedVideoPictureInPicture(
    CraWindowsPage* page,
    int automatic);

// Ends this page's existing video Picture in Picture session. Document Picture
// in Picture is not affected. Call on Chromium's UI thread.
__declspec(dllexport) void __cdecl CraCloseHostedVideoPictureInPicture(
    CraWindowsPage* page,
    int pause_video);

// Releases the handle. Valid on the host thread after ChromeMain returns.
// Releasing the handle does not close the tab.
__declspec(dllexport) void __cdecl CraReleaseHostedWebContents(CraWindowsPage* page);

// Whether any hosted page is playing media on Chromium's UI thread. Returns
// -1 while the browser UI is unavailable, zero when idle, and 1 when playing.
__declspec(dllexport) int __cdecl CraHostedMediaIsPlaying(void);

#ifdef __cplusplus
}  // extern "C"

class Profile;

namespace cra {

void InstallWindowsHostedPageMenuHooks();
void InstallWindowsHostedExclusiveAccessHook();
// A regular profile from the live hosted engine, borrowed on its UI thread.
Profile* GetLoadedHostedProfile(const wchar_t* folder);
}  // namespace cra

#endif

#endif  // CRA_WINDOWS_HOSTED_WEB_CONTENTS_H_
