#if os(Windows)
import AppKit
import Foundation
import WinSDK

enum NativePageAction: Int32 {
    case load = 0, back, forward, reload, reloadIgnoringCache, stop
}

struct NativeHostedPageEvent: Sendable {
    enum Kind: Int32, Sendable {
        case beganNavigation = 1, beganLoading, committed, changedTitle, stoppedLoading, finished, failed, closed
        case videoPictureInPictureChanged, audibleChanged, soundPlayingChanged, linkWindowRequested, exclusiveAccessChanged, fullscreenChanged, newTabRequested, mediaCaptureChanged, devToolsChanged, backgroundColorChanged, blockedPopupsChanged
    }

    let kind: Kind
    let url: String?
    let title: String?
    let canBack: Bool
    let canForward: Bool
    let status: Int32
}

@MainActor
struct NativeHostedPageAPI {
    typealias Create = @convention(c) (UnsafePointer<UInt16>?, Int32) -> OpaquePointer?
    typealias CreateWindowless = @convention(c) (UnsafePointer<UInt16>?) -> OpaquePointer?
    typealias WindowlessMessage = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    typealias ObserveWindowless = @convention(c) (OpaquePointer, UnsafeMutableRawPointer?, WindowlessMessage) -> Int32
    typealias SendWindowless = @convention(c) (OpaquePointer, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, Int) -> Int32
    typealias FindReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int32, Int32, Int32, Int32, Int32) -> Void
    typealias Find = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, Int, Int32, Int32, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?, FindReply?) -> Int32
    typealias StopFind = @convention(c) (OpaquePointer?, Int32) -> Void
    typealias DevTools = @convention(c) (OpaquePointer?, Int32, UnsafePointer<CChar>?) -> Int32
    typealias ExecuteJavaScript = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int, Int32) -> Int32
    typealias RunChromeCommand = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int) -> Int32
    typealias Contents = @convention(c) (OpaquePointer?) -> UnsafeMutableRawPointer?
    typealias Navigate = @convention(c) (OpaquePointer?, Int32, UnsafePointer<CChar>?) -> Int32
    typealias PopupSetting = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias BlockedPopupVisit = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?) -> Void
    typealias VisitBlockedPopups = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, BlockedPopupVisit) -> Int32
    typealias SiteAccessReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int) -> Void
    typealias ReadExtensionPageJSON = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, Int, UnsafeMutableRawPointer?, SiteAccessReply) -> Int32
    typealias RunExtensionActionMenu = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, Int, UnsafePointer<CChar>, Int32) -> Int32
    typealias SetExtensionSiteAccess = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, Int, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32
    typealias ProbeBackgroundColor = @convention(c) (OpaquePointer?, Int32) -> Void
    typealias Close = @convention(c) (OpaquePointer?) -> Void
    typealias VideoPictureInPicture = @convention(c) (OpaquePointer?, Int32) -> Void
    typealias Observer = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int32, Int32, Int32) -> Void
    typealias Observe = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, Observer?) -> Int32
    typealias LinkDrop = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Float, Float) -> Int32
    typealias SetLinkDrop = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, LinkDrop?) -> Int32
    typealias Attach = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Int32, Int32, Int32) -> Int32
    typealias Resize = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32, Int32, Int32) -> Int32
    typealias Show = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    typealias Detach = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    typealias HistoryReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    typealias ReadHistory = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, HistoryReply?) -> Int32
    typealias SetAudioMuted = @convention(c) (OpaquePointer?, Int32) -> Int32
    typealias PrintPage = @convention(c) (OpaquePointer?) -> Int32
    typealias ZoomLevel = @convention(c) (OpaquePointer?) -> Double
    typealias SetZoomLevel = @convention(c) (OpaquePointer?, Double) -> Void
    typealias SetPageScale = @convention(c) (OpaquePointer?, Double) -> Int32
    typealias AudioStatus = @convention(c) (OpaquePointer?) -> Int32
    typealias RestoreHistory = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafePointer<CChar>?) -> Int32
    typealias CertificateReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int) -> Void
    typealias ReadSSLStatus = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<UInt32>?,
                                               UnsafeMutablePointer<UInt32>?, UnsafeMutableRawPointer?, CertificateReply?) -> Int32

    let module: HMODULE
    let root: URL
    let downloads: NativeHostedDownloads
    let create: Create
    let createWindowless: CreateWindowless?
    let observeWindowless: ObserveWindowless?
    let sendWindowless: SendWindowless?
    let endIncognitoSession: (@convention(c) () -> Void)?
    let ensureProfile: NativeProfileLoads.Ensure
    let releaseProfile: NativeProfileLoads.Release
    let contents: Contents
    let find: Find?
    let stopFind: StopFind?
    let navigate: Navigate
    let close: Close
    let closeVideoPictureInPicture: VideoPictureInPicture?
    let requestVideoPictureInPicture: VideoPictureInPicture?
    let setAudioMuted: SetAudioMuted?
    let audioMuted: AudioStatus?
    let isCapturingUserMedia: AudioStatus?
    let printPage: PrintPage?
    let zoomLevel: ZoomLevel?
    let setZoomLevel: SetZoomLevel?
    let chromeZoomBubbleShowing: AudioStatus?
    let setPageScale: SetPageScale?
    let executeJavaScript: ExecuteJavaScript?
    let devTools: DevTools?
    let soundUncontrollable: AudioStatus?
    let mediaSession: NativeHostedMediaSession?
    let screenshots: NativeHostedScreenshots.API?
    let evaluation: NativeHostedEvaluation.API?
    let translation: NativeHostedTranslation?
    let release: Close
    let observe: Observe
    private let readExtensionSiteAccess: ReadExtensionPageJSON?
    let readExtensionActionMenu: ReadExtensionPageJSON?
    let runExtensionActionMenu: RunExtensionActionMenu?
    let setExtensionSiteAccess: SetExtensionSiteAccess?
    let popupSetting: PopupSetting?
    private let visitBlockedPopups: VisitBlockedPopups?
    let probeBackgroundColor: ProbeBackgroundColor?
    let scrollbarWidth: (@convention(c) () -> Int32)?
    let setLinkDrop: SetLinkDrop?
    let attach: Attach
    let resize: Resize
    let show: Show
    let edit: Show?
    let runChromeCommand: RunChromeCommand?
    let focus: Show
    let detach: Detach
    let exitFullscreen: Detach?
    private let readHistory: ReadHistory
    private let restoreHistory: RestoreHistory
    private let readSSLStatus: ReadSSLStatus?

    init?(module: HMODULE, profileRoot: String) {
        func resolve<T>(_ symbol: String, as type: T.Type) -> T? {
            guard let address = GetProcAddress(module, symbol) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let downloads = NativeHostedDownloads(module: module),
              let create = resolve("CraCreateHostedWebContents", as: Create.self),
              let ensureProfile = resolve("CraEnsureHostedProfileLoaded", as: NativeProfileLoads.Ensure.self),
              let releaseProfile = resolve("CraReleaseHostedProfileLoad", as: NativeProfileLoads.Release.self),
              let contents = resolve("CraGetHostedWebContents", as: Contents.self),
              let navigate = resolve("CraNavigateHostedWebContents", as: Navigate.self),
              let close = resolve("CraCloseHostedWebContents", as: Close.self),
              let release = resolve("CraReleaseHostedWebContents", as: Close.self),
              let observe = resolve("CraObserveHostedWebContents", as: Observe.self),
              let attach = resolve("CraAttachWindowsViewport", as: Attach.self),
              let resize = resolve("CraResizeWindowsViewport", as: Resize.self),
              let show = resolve("CraShowWindowsViewport", as: Show.self),
              let focus = resolve("CraFocusWindowsViewport", as: Show.self),
              let detach = resolve("CraDetachWindowsViewport", as: Detach.self),
              let readHistory = resolve("CraReadHostedPageHistory", as: ReadHistory.self),
              let restoreHistory = resolve("CraRestoreHostedPageHistory", as: RestoreHistory.self) else { return nil }
        self.module = module
        self.downloads = downloads
        self.root = URL(fileURLWithPath: profileRoot, isDirectory: true).standardizedFileURL
        self.create = create
        readExtensionSiteAccess = resolve("CraVisitHostedExtensionSiteAccess", as: ReadExtensionPageJSON.self)
        readExtensionActionMenu = resolve("CraVisitHostedExtensionActionMenu", as: ReadExtensionPageJSON.self)
        runExtensionActionMenu = resolve("CraRunHostedExtensionActionMenu", as: RunExtensionActionMenu.self)
        setExtensionSiteAccess = resolve("CraSetHostedExtensionSiteAccess", as: SetExtensionSiteAccess.self)
        popupSetting = resolve("CraHostedPopupSiteSetting", as: PopupSetting.self)
        visitBlockedPopups = resolve("CraVisitHostedBlockedPopups", as: VisitBlockedPopups.self)
        probeBackgroundColor = resolve("CraProbeHostedPageBackgroundColor", as: ProbeBackgroundColor.self)
        scrollbarWidth = resolve("CraHostedPageScrollbarWidth", as: (@convention(c) () -> Int32).self)
        createWindowless = resolve("CraCreateHostedWindowlessPage", as: CreateWindowless.self)
        observeWindowless = resolve("CraObserveHostedWindowlessPageProtocol", as: ObserveWindowless.self)
        sendWindowless = resolve("CraSendHostedWindowlessPageProtocol", as: SendWindowless.self)
        endIncognitoSession = resolve("CraEndHostedIncognitoSession", as: (@convention(c) () -> Void).self)
        self.ensureProfile = ensureProfile
        self.releaseProfile = releaseProfile
        self.contents = contents
        find = resolve("CraFindHostedText", as: Find.self)
        stopFind = resolve("CraStopHostedFind", as: StopFind.self)
        self.navigate = navigate
        self.close = close
        closeVideoPictureInPicture = resolve("CraCloseHostedVideoPictureInPicture", as: VideoPictureInPicture.self)
        requestVideoPictureInPicture = resolve("CraRequestHostedVideoPictureInPicture", as: VideoPictureInPicture.self)
        setAudioMuted = resolve("CraSetHostedAudioMuted", as: SetAudioMuted.self)
        audioMuted = resolve("CraHostedAudioMuted", as: AudioStatus.self)
        isCapturingUserMedia = resolve("CraHostedIsCapturingUserMedia", as: AudioStatus.self)
        printPage = resolve("CraPrintHostedPage", as: PrintPage.self)
        zoomLevel = resolve("CraHostedPageZoomLevel", as: ZoomLevel.self)
        setZoomLevel = resolve("CraSetHostedPageZoomLevel", as: SetZoomLevel.self)
        chromeZoomBubbleShowing = resolve("CraHostedChromeZoomBubbleShowing", as: AudioStatus.self)
        setPageScale = resolve("CraSetHostedPageScale", as: SetPageScale.self)
        executeJavaScript = resolve("CraExecuteHostedPageJavaScript", as: ExecuteJavaScript.self)
        devTools = resolve("CraRunHostedDevTools", as: DevTools.self)
        soundUncontrollable = resolve("CraHostedSoundUncontrollable", as: AudioStatus.self)
        mediaSession = NativeHostedMediaSession(module: module)
        if let capture = resolve("CraCaptureHostedScreenshot", as: NativeHostedScreenshots.Capture.self),
           let release = resolve("CraReleaseHostedScreenshot", as: NativeHostedScreenshots.Release.self) {
            screenshots = NativeHostedScreenshots.API(capture: capture, release: release)
        } else {
            screenshots = nil
        }
            if let evaluate = resolve("CraEvaluateHostedPage", as: NativeHostedEvaluation.Evaluate.self),
           let release = resolve("CraReleaseHostedEvaluation", as: NativeHostedEvaluation.Release.self) {
            evaluation = NativeHostedEvaluation.API(evaluate: evaluate, release: release)
        } else {
            evaluation = nil
        }
        translation = NativeHostedTranslation(module: module)
        self.release = release
        self.observe = observe
        setLinkDrop = resolve("CraSetHostedPageLinkDropHandler", as: SetLinkDrop.self)
        self.attach = attach
        self.resize = resize
        self.show = show
        edit = resolve("CraRunFocusedPageEdit", as: Show.self)
        runChromeCommand = resolve("CraRunHostedChromeCommand", as: RunChromeCommand.self)
        self.focus = focus
        self.detach = detach
        exitFullscreen = resolve("CraExitWindowsViewportFullscreen", as: Detach.self)
        self.readHistory = readHistory
        self.restoreHistory = restoreHistory
        readSSLStatus = resolve("CraReadHostedSSLStatus", as: ReadSSLStatus.self)
    }

    func createPage(profileFolder: String?, incognito: Bool) -> OpaquePointer? {
        guard !incognito || endIncognitoSession != nil else { return nil }
        guard let profileFolder else { return create(nil, incognito ? 1 : 0) }
        return (Array(profileFolder.utf16) + [0]).withUnsafeBufferPointer {
            create($0.baseAddress, incognito ? 1 : 0)
        }
    }

    func createWindowlessPage(profileFolder: String?) -> OpaquePointer? {
        guard let createWindowless else { return nil }
        guard let profileFolder else { return createWindowless(nil) }
        return (Array(profileFolder.utf16) + [0]).withUnsafeBufferPointer {
            createWindowless($0.baseAddress)
        }
    }

    func history(of page: OpaquePointer) -> String? {
        var json: String?
        let success = withUnsafeMutablePointer(to: &json) {
            readHistory(page, UnsafeMutableRawPointer($0), Self.historyReply)
        }
        return success != 0 ? json : nil
    }

    func restore(_ history: SavedNativePageHistory, at url: String, on page: OpaquePointer) -> Int {
        guard !url.utf8.contains(0) else { return 0 }
        return history.base64.withCString { bytes in
            url.withCString { expected in Int(restoreHistory(page, bytes, history.index, expected)) }
        }
    }

    func extensionSiteAccess(of page: OpaquePointer, id: String) -> [String: Any]? {
        extensionPageJSON(of: page, id: id, using: readExtensionSiteAccess)
    }

    func extensionActionMenu(of page: OpaquePointer, id: String) -> [[String: Any]] {
        extensionPageJSON(of: page, id: id, using: readExtensionActionMenu)?["rows"] as? [[String: Any]] ?? []
    }

    private func extensionPageJSON(of page: OpaquePointer, id: String, using read: ReadExtensionPageJSON?) -> [String: Any]? {
        guard let read else { return nil }
        var result: [String: Any]?
        let accepted = withUnsafeMutablePointer(to: &result) { destination in
            id.withCString { value in
                read(page, value, id.utf8.count, destination) { context, bytes, count in
                    guard let context, let bytes, count > 0 else { return }
                    let data = Data(bytes: bytes, count: count)
                    context.assumingMemoryBound(to: [String: Any]?.self).pointee =
                        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
            }
        }
        return accepted == 1 ? result : nil
    }

    func blockedPopups(of page: OpaquePointer) -> (ids: [NSNumber], urls: [String])? {
        guard let visitBlockedPopups else { return nil }
        var result: ([NSNumber], [String]) = ([], [])
        let read = withUnsafeMutablePointer(to: &result) { buffer in
            visitBlockedPopups(page, buffer, Self.receiveBlockedPopup)
        }
        return read == 1 ? result : nil
    }

    private static let receiveBlockedPopup: BlockedPopupVisit = { context, id, url in
        guard let context, let url else { return }
        let result = context.assumingMemoryBound(to: ([NSNumber], [String]).self)
        result.pointee.0.append(NSNumber(value: id))
        result.pointee.1.append(String(cString: url))
    }

    func sslStatus(of page: OpaquePointer) -> CraSSLStatus? {
        guard let readSSLStatus else { return nil }
        let result = CraSSLStatus()
        var secure: Int32 = 0
        var certStatus: UInt32 = 0
        var contentStatus: UInt32 = 0
        let borrowed = Unmanaged.passUnretained(result).toOpaque()
        guard readSSLStatus(page, &secure, &certStatus, &contentStatus, borrowed, Self.receiveCertificate) != 0 else { return nil }
        result.secureConnection = secure != 0
        result.certStatus = UInt(certStatus)
        result.contentStatus = UInt(contentStatus)
        return result
    }

    private static let receiveCertificate: CertificateReply = { context, der, length in
        guard let context, let der, length > 0 else { return }
        Unmanaged<CraSSLStatus>.fromOpaque(context).takeUnretainedValue().certificates.append(Data(bytes: der, count: length))
    }

    private static let historyReply: HistoryReply = { context, json in
        guard let context, let json else { return }
        context.assumingMemoryBound(to: Optional<String>.self).pointee = String(cString: json)
    }
}

@MainActor
enum NativeHostedPages {
    static var api: NativeHostedPageAPI?
    static var running: [UInt: CraBrowser] = [:]
    static var nextToken: UInt = 0
    static var historyBinding: CraCEFRuntime.NativeHistoryBinding?
    static var stopping = false

    static let windowlessMessage: NativeHostedPageAPI.WindowlessMessage = { cookie, json in
        guard let cookie, let json else { return }
        let token = UInt(bitPattern: cookie)
        let message = String(cString: json)
        DispatchQueue.main.async { running[token]?.receiveWindowlessProtocol(message) }
    }

    static let linkDrop: NativeHostedPageAPI.LinkDrop = { cookie, url, title, x, y in
        guard let cookie, let url else { return 0 }
        return MainActor.assumeIsolated {
            running[UInt(bitPattern: cookie)]?.routeNativeLinkDrop(url: String(cString: url),
                                                                  title: title.map { String(cString: $0) } ?? "",
                                                                  x: x, y: y) == true ? 1 : 0
        }
    }

    static let observer: NativeHostedPageAPI.Observer = { cookie, kind, url, title, back, forward, status in
        guard let cookie, let kind = NativeHostedPageEvent.Kind(rawValue: kind) else { return }
        let token = UInt(bitPattern: cookie)
        let event = NativeHostedPageEvent(kind: kind, url: url.map { String(cString: $0) },
                                          title: title.map { String(cString: $0) },
                                          canBack: back != 0, canForward: forward != 0, status: status)
        DispatchQueue.main.async {
            running[token]?.receiveNative(event)
        }
    }
}

extension CraCEFRuntime {
    /// Returns a release callback. The argument tells it whether the WebContents
    /// is still live and can be unregistered.
    public typealias NativeHistoryBinding = (NSView, UnsafeMutableRawPointer, HMODULE) -> ((Bool) -> Void)?

    public static func configureNativePages(chromeModule: HMODULE, profileRoot: String,
                                            historyBinding: NativeHistoryBinding? = nil) -> Bool {
        guard !NativeHostedPages.stopping, !usesIsolatedPages else { return false }
        if let api = NativeHostedPages.api {
            guard api.module == chromeModule,
                  api.root == URL(fileURLWithPath: profileRoot, isDirectory: true).standardizedFileURL else { return false }
        } else {
            guard let api = NativeHostedPageAPI(module: chromeModule, profileRoot: profileRoot) else { return false }
            NativeHostedPages.api = api
            applyHostedPrivacySettings()
            applyHostedWebsiteAppearance()
            observeHostedWebsiteAppearance()
            startProfileNotificationsIfRequested()
            observeHostedExtensionSettings()
            applyHostedPageMenu()
            applyHostedTabAdoption()
            applyInstalledAppLinkHandler()
            observeHostedDNS()
            api.downloads.registerDestinationPolicy()
        }
        if let historyBinding { NativeHostedPages.historyBinding = historyBinding }
        return true
    }

    public static func stopNativePages() {
        NativeHostedPages.stopping = true
        stopNativeBrowserDiagnostics()
        stopHostedTabAdoption()
        NativeHostedPluginFetch.stop()
        setProfileLoadedHandler(nil)
        setExtensionSettingsChangeHandler(nil)
        setSecureDNSChangeHandler(nil)
        setImageSearchTitle(nil)
        NativeHostedPages.api?.downloads.stop()
        NativeHostedDownloads.withoutPage = nil
        NativeHostedDownloads.destinationPolicy = nil
        finishPendingHistorySearches()
        stopInstalledApps()
        NativeProfileLoads.failPending()
        for browser in Array(NativeHostedPages.running.values) {
            browser.stopNativePage()
        }
        NativeHostedPages.historyBinding = nil
        NativeHostedPages.api = nil
    }
}
#endif
