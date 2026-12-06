#if os(Windows)
import AppKit
import CraCefTransport
import Foundation

public enum CraExclusiveAccessNotice: Int {
    case none = 0, fullscreen, fullscreenPointerLock, pointerLock, keyboardLock
    case browserFullscreen, extensionFullscreen
}

public enum CraLinkWindow: Int { case new = 0, incognito, little }

public enum CraFindAction: Int { case show, next, previous }

public enum CraMediaSessionState: Int {
    case inactive = 0, active, ducking, suspended
}

@preconcurrency @MainActor
public protocol CraBrowserDelegate: AnyObject {
    func browser(_ browser: CraBrowser, didChangeTitle title: String)
    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String)
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String)
    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool
    func browser(_ browser: CraBrowser, didChangeBlockedPopups ids: [NSNumber], urls: [String])
    func browser(_ browser: CraBrowser, didChangeURL url: String)
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool)
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool)
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int)
    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int)
    func browser(_ browser: CraBrowser, didRestoreHistoryEntries count: Int, error: String?)
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo)
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void)
    func browser(_ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool)
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool)
    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool)
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser?
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool)
    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow)
    func browser(_ browser: CraBrowser, didChangeTranslateState state: String)
    func browserRequestsPageTranslation(_ browser: CraBrowser)
    func browserDidClose(_ browser: CraBrowser)
    func browser(_ browser: CraBrowser, didChangeAudible audible: Bool)
    func browser(_ browser: CraBrowser, didChangeSoundPlaying playing: Bool)
    func browser(_ browser: CraBrowser, didChangeMediaSessionState state: CraMediaSessionState, controllable: Bool)
    func browserDidChangeMediaSessionCall(_ browser: CraBrowser)
    func browser(_ browser: CraBrowser, didChangeMediaCapture capturing: Bool)
    func browserDidOpenUndockedDevTools(_ browser: CraBrowser)
    func browserDidCloseDevTools(_ browser: CraBrowser)
    func browser(_ browser: CraBrowser, didChangePictureInPicture active: Bool)
    func browser(_ browser: CraBrowser, didChangePictureInPicturePlayback playing: Bool)
    func browser(_ browser: CraBrowser, acceptsDroppedLink url: String, title: String, at point: NSPoint) -> Bool
}

public extension CraBrowserDelegate {
    // These observers are @optional in the original CraCEF header.
    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool { false }
    func browser(_ browser: CraBrowser, didChangeBlockedPopups ids: [NSNumber], urls: [String]) {}
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {}
    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int) {}

    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? { nil }

    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {}
    func browser(_ browser: CraBrowser, didChangeTranslateState state: String) {}
    func browserRequestsPageTranslation(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool) {}
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {}
    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow) {}

    func browser(_ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool) {}
    func browser(_ browser: CraBrowser, didChangeAudible audible: Bool) {}
    func browser(_ browser: CraBrowser, didChangeSoundPlaying playing: Bool) {}
    func browser(_ browser: CraBrowser, didChangeMediaSessionState state: CraMediaSessionState, controllable: Bool) {}
    func browserDidChangeMediaSessionCall(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didChangeMediaCapture capturing: Bool) {}
    func browserDidOpenUndockedDevTools(_ browser: CraBrowser) {}
    func browserDidCloseDevTools(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didChangePictureInPicture active: Bool) {}
    func browser(_ browser: CraBrowser, didChangePictureInPicturePlayback playing: Bool) {}
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {}
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) { completion(false) }
    func browser(_ browser: CraBrowser, didRestoreHistoryEntries count: Int, error: String?) {}
    func browser(_ browser: CraBrowser, acceptsDroppedLink url: String, title: String, at point: NSPoint) -> Bool { false }
}

enum NativeVideoPictureInPictureState: Int32 {
    case closed = 0, paused, playing
}

public final class CraSSLStatus: NSObject {
    public var secureConnection = false
    public var certStatus: UInt = 0
    public var contentStatus: UInt = 0
    public var certificates: [Data] = []
}

private struct PageEvent: Decodable {
    let kind: String
    let value: String?
    let status: Int?
    let loading: Bool?
    let back: Bool?
    let forward: Bool?
    let first: Bool?
}

private struct PageCommand: Encodable {
    let kind: String
    var url: String?
    var width: Int?
    var height: Int?
    var visible: Bool?
}

private struct PagePixels {
    let width: Int
    let height: Int
    let data: Data
}

private final class PageTransport {
    private let frame: OpaquePointer
    private let process: OpaquePointer
    private var sequence: UInt64 = 0

    init?(helper: URL, directory: URL, port: UInt16) {
        let key = Array(UUID().uuidString.utf16) + [0]
        let executable = Array(helper.path.utf16) + [0]
        let scratch = Array(directory.path.utf16) + [0]
        guard let frame = key.withUnsafeBufferPointer({ craCefFrameCreate($0.baseAddress) }) else { return nil }
        let child = executable.withUnsafeBufferPointer { helper in
            scratch.withUnsafeBufferPointer { directory in
                key.withUnsafeBufferPointer { name in
                    craCefProcessStart(helper.baseAddress, directory.baseAddress, name.baseAddress, port)
                }
            }
        }
        guard let child else { craCefFrameRelease(frame); return nil }
        self.frame = frame
        process = child
    }

    deinit {
        craCefProcessRelease(process)
        craCefFrameRelease(frame)
    }

    var isRunning: Bool { craCefProcessIsRunning(process) != 0 }
    func clearStartupTimeout() { craCefProcessSetTimeout(process, 0) }
    func armCloseTimeout() { craCefProcessSetTimeout(process, 5000) }

    func latestPixels() -> PagePixels? {
        var snapshot = CraCefFrameSnapshot()
        guard craCefFrameRead(frame, sequence, &snapshot) != 0, let pixels = snapshot.pixels else { return nil }
        sequence = snapshot.sequence
        let width = Int(snapshot.width), height = Int(snapshot.height)
        return PagePixels(width: width, height: height,
                          data: Data(bytesNoCopy: pixels, count: width * height * 4, deallocator: .free))
    }
}

@MainActor
private enum PageProbe {
    struct Configuration {
        let helper: URL
        let root: URL
        let port: UInt16

        func owns(_ path: String?) -> Bool {
            guard let path else { return true }
            return URL(fileURLWithPath: path).standardizedFileURL.path == root.standardizedFileURL.path
        }
    }

    static var configuration: Configuration?
    static var running: [ObjectIdentifier: CraBrowser] = [:]
}

extension CraCEFRuntime {
    /// Supplies an owned scratch location and the owned local HTTP fixture.
    public static func configureIsolatedPages(helper: URL, profile: URL, fixturePort: UInt16) {
        precondition(PageProbe.running.isEmpty && NativeHostedPages.api == nil && !NativeHostedPages.stopping)
        PageProbe.configuration = .init(helper: helper, root: profile, port: fixturePort)
    }

    static var usesIsolatedPages: Bool { PageProbe.configuration != nil }

    public static func liveBrowserCount() -> Int { CraBrowser.openCount }

    public static func supportsSparePages() -> Bool {
        !NativeHostedPages.stopping && (NativeHostedPages.api != nil || usesIsolatedPages)
    }

    /// Deliver CEF notifications during the Windows host's main-thread tick.
    public static func pumpIsolatedPages() {
        for browser in Array(PageProbe.running.values) { browser.pump() }
    }
}

@preconcurrency @MainActor
open class CraBrowser: NSObject {
    // The macOS bridge counts the original CraBrowser lifetime, including
    // spares and popup owners waiting for their WebContents to attach.
    fileprivate static var openCount = 0
    public weak var delegate: CraBrowserDelegate?
    public let profilePath: String?
    public let isIncognito: Bool
    open var containerView: NSView { view }

    /// Windows hosts the native viewport directly under the window containing
    /// this view. There is no separately managed Chrome page window.
    open var hostWindow: NSWindow? { nil }

    public nonisolated static func isPageContainer(_ view: NSView) -> Bool {
        view is WindowsPageView
    }
    open private(set) var currentURL = ""
    open private(set) var currentTitle = ""
    open private(set) var isLoading = false
    open private(set) var hasCommittedLoad = false
    public private(set) var navigatingURL: String?
    public private(set) var navigationStarts = 0
    open private(set) var canGoBack = false
    open private(set) var canGoForward = false
    open private(set) var isCreated = false
    public private(set) var isAudible = false
    /// Media-session control events are independent of native tab audibility.
    public private(set) var reportsMediaSession = false

    public var devToolsAction: String?
    open var hasDevTools: Bool {
        guard let native else { return false }
        return native.api.devTools?(native.page, NativeDevToolsOperation.query.rawValue, nil) == 1
    }

    /// The Windows frontend belongs to a native Chromium window outside AppKit.
    public var devToolsWindow: NSWindow? { nil }

    private enum NativeDevToolsOperation: Int32 { case query, show, close, apply }
    private var askedForDevTools = false
    private var reportedDevToolsOpen = false

    public var isCapturingMedia: Bool {
        guard let native else { return false }
        return native.api.isCapturingUserMedia?(native.page) == 1
    }

    public var hasUncontrollableSound: Bool {
        guard let native else { return true }
        return native.api.soundUncontrollable?(native.page) != 0
    }
    public var isInPictureInPicture: Bool { videoPictureInPicture != .closed }
    public var isPictureInPicturePlaying: Bool { videoPictureInPicture == .playing }
    private var videoPictureInPicture = NativeVideoPictureInPictureState.closed
    open private(set) var isClosed = false
    public private(set) var isSpare = false
    public private(set) var testedEngineVersion: String?
    public private(set) var testedNativeClose = false
    public var hasExitedProbeProcess: Bool { transport == nil }
    public var userInfo: Any?
    public var isAgent: Bool { isWindowless }
    public var interceptedDragData: String?
    public var suppressesContextMenu = false
    nonisolated public var agentDownloadReady: Bool { true }
    public var holdsEscapeKey: Bool { false }
    public var infoBars: [[String: Any]] { [] }
    public var isBeingShared: Bool { false }
    public var canShareInstead: Bool { false }

    private lazy var view = WindowsPageView(frame: .zero)
    private var isWindowless = false
    private var countsAsHostedBrowser = false
    public private(set) var closedByPage = false
    public var devToolsEventHandler: ((String, String) -> Void)?
    private var nextWindowlessCommand: Int32 = 0
    private var windowlessCommands: [Int32: (String?, String?) -> Void] = [:]
    private var transport: PageTransport?
    private var directory: URL?
    private var sequence = 0
    private var lastSize: ViewSize?
    private var requestedURL: String?
    private var pendingHistory: SavedNativePageHistory?
    private var closing = false
    private var lastFinish: (url: String, status: Int)?
    private var native: (api: NativeHostedPageAPI, page: OpaquePointer, token: UInt)?
    private var pendingProfile: UInt?
    private var pendingScreenshot: UInt?
    private struct FindRequest: Equatable {
        let generation: UUID
        let quote: Bool
    }
    private var findRequest: FindRequest?
    private var audioMuteChoice: Bool?
    private var pendingEvaluations: Set<UInt> = []
    private var releaseHistoryBinding: ((Bool) -> Void)?
    private var viewportParent: UnsafeMutableRawPointer?
    private var viewportBounds: NativeViewportBounds?
    private var viewportVisible = false
    private var updatingViewport = false

    private struct ViewSize: Equatable {
        let width: Int
        let height: Int
        let visible: Bool
    }

    /// Native pages such as Easels own their own view and never enter Chromium's browser count.
    public override init() {
        profilePath = nil
        isIncognito = false
        super.init()
    }

    public init(spareWithFrame frame: NSRect, profilePath: String?) {
        self.profilePath = profilePath
        isIncognito = false
        super.init()
        configurePage(frame: frame, url: nil, delegate: nil, spare: true)
    }

    public init(agentURL: String, profilePath: String?) {
        self.profilePath = profilePath
        isIncognito = false
        super.init()
        configurePage(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), url: agentURL,
                      delegate: nil, windowless: true)
    }

    // The Objective-C bridge exposes each of these initializers as overridable.
    public init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?) {
        profilePath = nil
        isIncognito = false
        super.init()
        configurePage(frame: frame, url: url, delegate: delegate)
    }

    public init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool) {
        profilePath = nil
        isIncognito = incognito
        super.init()
        configurePage(frame: frame, url: url, delegate: delegate)
    }

    public init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool, profilePath: String?) {
        self.profilePath = profilePath
        isIncognito = incognito
        super.init()
        configurePage(frame: frame, url: url, delegate: delegate)
    }

    public init(frame: NSRect, extensionSidePanelURL url: String, delegate: CraBrowserDelegate?, profilePath: String?) {
        self.profilePath = profilePath
        isIncognito = false
        super.init()
        configurePage(frame: frame, url: url, delegate: delegate)
    }

    public init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, incognito: Bool,
                profilePath: String?, history: [String: Any]?) {
        self.profilePath = profilePath
        isIncognito = incognito
        super.init()
        configurePage(frame: frame, url: url, delegate: delegate, history: history)
    }

    private func configurePage(frame: NSRect, url: String?, delegate: CraBrowserDelegate?,
                               history: [String: Any]? = nil, spare: Bool = false,
                               windowless: Bool = false) {
        view.frame = frame
        isWindowless = windowless
        self.delegate = delegate
        requestedURL = url
        pendingHistory = SavedNativePageHistory(history, incognito: isIncognito)
        isSpare = spare
        countsAsHostedBrowser = true
        CraBrowser.openCount += 1
        if spare || url != nil {
            start()
            if isCreated && !isSpare { navigate() }
        }
    }

    public func takeSpare(withURL url: String, history: [String: Any]?) {
        guard isSpare, isCreated, !isClosed else { return }
        isSpare = false
        if let native {
            native.api.downloads.watch(native.page, token: native.token)
            native.api.translation?.watch(native.page, token: native.token)
        }
        probeBackgroundColor()
        requestNavigation(url, restoring: history)
        syncViewport()
    }

    private static var pageCanvasIsDark: Bool {
        let mode = CraCEFRuntime.websiteAppearance()
        return mode == 2 || (mode == 0 && NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    public static var pageCanvasColor: NSColor { pageCanvasIsDark ? .black : .white }

    public static var pageScrollbarWidth: Double {
        Double(NativeHostedPages.api?.scrollbarWidth?() ?? 0)
    }

    public func matchesExtensionProfile(_ path: String?) -> Bool {
        guard !isIncognito, !isWindowless, !closing, !isClosed, let native else { return false }
        func folder(_ path: String?) -> String? {
            guard let path else { return "Default" }
            return NativeProfileFolder.leaf(for: path, under: native.api.root)
        }
        guard let actual = folder(profilePath), let expected = folder(path) else { return false }
        return actual.caseInsensitiveCompare(expected) == .orderedSame
    }

    public func extensionActionMenuItems(_ id: String) -> [[String: Any]] {
        guard !isIncognito, !isWindowless, !isSpare, !closing, !isClosed, let native,
              CraCEFRuntime.isHostedExtensionID(id) else { return [] }
        return native.api.extensionActionMenu(of: native.page, id: id)
    }

    public func runExtensionMenuItem(_ itemID: String, extension id: String, navigation: Int) -> Bool {
        guard !isIncognito, !isWindowless, !isSpare, !closing, !isClosed, let native,
              let run = native.api.runExtensionActionMenu, CraCEFRuntime.isHostedExtensionID(id),
              let navigation = Int32(exactly: navigation), !itemID.isEmpty, !itemID.utf8.contains(0) else { return false }
        return id.withCString { extensionID in
            itemID.withCString { run(native.page, extensionID, id.utf8.count, $0, navigation) == 1 }
        }
    }

    public func extensionSiteAccess(_ id: String) -> [String: Any]? {
        guard !isIncognito, !isWindowless, !closing, !isClosed, let native,
              CraCEFRuntime.isHostedExtensionID(id) else { return nil }
        return native.api.extensionSiteAccess(of: native.page, id: id)
    }

    public func setExtensionSiteAccess(_ access: String, extension id: String,
                                       expectedOrigin: String? = nil) -> Bool {
        guard !isIncognito, !isWindowless, !closing, !isClosed, let native,
              let set = native.api.setExtensionSiteAccess, CraCEFRuntime.isHostedExtensionID(id),
              let origin = expectedOrigin ?? (extensionSiteAccess(id)?["origin"] as? String),
              !access.utf8.contains(0), !origin.utf8.contains(0) else { return false }
        return id.withCString { idBytes in
            access.withCString { mode in
                origin.withCString { set(native.page, idBytes, id.utf8.count, mode, $0) == 1 }
            }
        }
    }

    public func uninstallExtension(_ id: String) -> Bool {
        guard native != nil, !isWindowless, !isIncognito, !isSpare, !isClosed, !closing else { return false }
        return CraCEFRuntime.uninstallExtension(id, profilePath: profilePath)
    }

    public var popupsAllowed: Bool {
        guard !isWindowless, !isClosed, !closing, let native else { return false }
        return native.api.popupSetting?(native.page, -1) == 1
    }

    public func setPopupsAllowed(_ allowed: Bool) {
        guard !isWindowless, !isClosed, !closing, let native else { return }
        _ = native.api.popupSetting?(native.page, allowed ? 1 : 0)
    }

    open func probeBackgroundColor() {
        guard !isWindowless, !isClosed, !closing, let native else { return }
        native.api.probeBackgroundColor?(native.page, Self.pageCanvasIsDark ? 1 : 0)
    }

    open func loadURL(_ url: String) {
        requestNavigation(url, restoring: nil)
    }

    private func requestNavigation(_ url: String, restoring history: [String: Any]?) {
        guard !isClosed, !closing, !isSpare else { return }
        requestedURL = url
        pendingHistory = SavedNativePageHistory(history, incognito: isIncognito)
        if transport == nil && native == nil && pendingProfile == nil { start() }
        if isCreated { navigate() }
    }

    public func prepareAppInstall(_ completion: @escaping ([String: Any]?) -> Void) {
        guard !isIncognito, !isSpare, !isClosed, !closing, hasCommittedLoad,
              !NativeHostedPages.stopping, let native else { completion(nil); return }
        NativeHostedAppInstalls.prepare(module: native.api.module, page: native.page, completion: completion)
    }

    public func finishAppInstall(named name: String?, completion: @escaping (String?) -> Void) {
        guard !isIncognito, !isSpare, !isClosed, !closing,
              !NativeHostedPages.stopping, let native else { completion(nil); return }
        NativeHostedAppInstalls.finish(module: native.api.module, page: native.page, name: name, completion: completion)
    }

    open func goBack() { command("back", action: .back) }
    open func goForward() { command("forward", action: .forward) }
    open func reload() { command("reload", action: .reload) }
    open func reloadIgnoringCache() { command("reloadIgnoringCache", action: .reloadIgnoringCache) }
    open func stopLoading() { command("stop", action: .stop) }

    public func showDevToolsInspectingPoint(_ point: NSPoint) {
        devToolsAction = "inspect"
        showDevTools()
    }

    public func showDevTools() {
        guard !closing, !isClosed, !isSpare, !NativeHostedPages.stopping else { return }
        askedForDevTools = true
        if !runDevTools(.show) { reportDevTools(opened: false) }
    }

    public func closeDevTools() {
        if !runDevTools(.close) { reportDevTools(opened: false) }
    }

    public func applyDevToolsAction() {
        _ = runDevTools(.apply)
    }

    private func runDevTools(_ operation: NativeDevToolsOperation) -> Bool {
        guard let native, let run = native.api.devTools else { return false }
        let action = devToolsAction ?? ""
        if operation != .close { devToolsAction = nil }
        return action.withCString { run(native.page, operation.rawValue, $0) == 1 }
    }

    private func reportDevTools(opened: Bool) {
        if opened {
            guard !reportedDevToolsOpen, !isClosed, !closing else { return }
            reportedDevToolsOpen = true
            delegate?.browserDidOpenUndockedDevTools(self)
        } else if reportedDevToolsOpen || askedForDevTools {
            reportedDevToolsOpen = false
            askedForDevTools = false
            delegate?.browserDidCloseDevTools(self)
        }
    }

    open func executeJavaScript(_ script: String) {
        executeJavaScript(script, inDevTools: false)
    }

    public func executeJavaScript(_ script: String, inDevTools: Bool) {
        guard !closing, !isClosed, !isSpare, !NativeHostedPages.stopping,
              let native, let execute = native.api.executeJavaScript else { return }
        script.withCString { _ = execute(native.page, $0, script.utf8.count, inDevTools ? 1 : 0) }
    }

    public func runChromeCommand(_ name: String) -> Bool {
        guard !closing, !isClosed, !isSpare, let native, let run = native.api.runChromeCommand else { return false }
        return name.withCString { run(native.page, $0, name.utf8.count) != 0 }
    }

    open func responds(to selector: Selector) -> Bool {
        switch selector {
        case Selector("runExtensionCommand:extension:"),
             Selector("allowAppLinkScheme:fromOrigin:"),
             Selector("extensionActionMenuItems:"),
             Selector("runExtensionMenuItem:extension:"),
             Selector("extensionSiteAccess:"),
             Selector("setExtensionSiteAccess:extension:"),
             Selector("uninstallExtension:"),
             Selector("runChromeCommand:"),
             Selector("prepareAppInstall:"),
             Selector("finishAppInstallNamed:completion:"),
             Selector("infoBar:action:"),
             Selector("setBoostTint:"),
             Selector("shareInstead"),
             Selector("chromeZoomBubbleShowing"),
             Selector("disconnectDevToolsHost:"):
            return true
        default:
            return false
        }
    }

    public func runExtensionCommand(_ command: String, extension extensionID: String) -> Bool { false }

    public func allowAppLink(scheme: String, fromOrigin origin: String) {}

    public func infoBar(_ identifier: Int, action: String) {}

    public func setBoostTint(_ tint: String?) {}

    public func shareInstead() -> Bool { false }

    public func startAgentDownload(_ url: String, path: String,
                                   update: @escaping (CraDownloadInfo) -> Void) -> Bool { false }

    nonisolated public func cancelAgentDownload() {}

    public func disconnectDevToolsHost(_ completion: @escaping (String) -> Void) {
        completion("unavailable")
    }

    open func print() {
        guard !closing, !isClosed, !isSpare, !NativeHostedPages.stopping,
              let native else { return }
        _ = native.api.printPage?(native.page)
    }

    open func zoomLevel() -> Double {
        guard let native else { return 0 }
        return native.api.zoomLevel?(native.page) ?? 0
    }

    open func setZoomLevel(_ level: Double) {
        guard !closing, !isClosed, !isSpare, let native else { return }
        native.api.setZoomLevel?(native.page, level)
    }

    public func chromeZoomBubbleShowing() -> Bool {
        guard let native else { return false }
        return native.api.chromeZoomBubbleShowing?(native.page) == 1
    }

    public func findText(_ text: String, forward: Bool, matchCase: Bool, findNext: Bool, generation: UUID, quote: Bool) {
        guard !closing, !isClosed, !isSpare, let native, let find = native.api.find,
              native.api.stopFind != nil else { return }
        let request = FindRequest(generation: generation, quote: quote)
        findRequest = request
        let accepted = Array(text.utf16).withUnsafeBufferPointer { buffer in
            find(native.page, buffer.baseAddress, buffer.count, forward ? 1 : 0, matchCase ? 1 : 0,
                 generation.uuidString, quote ? 1 : 0, UnsafeMutableRawPointer(bitPattern: native.token), Self.findReply)
        }
        if accepted == 0 { findRequest = nil }
    }

    public func stopFinding(_ clearSelection: Bool) {
        findRequest = nil
        if let native { native.api.stopFind?(native.page, clearSelection ? 1 : 0) }
    }

    private static let findReply: NativeHostedPageAPI.FindReply = { context, id, quote, count, active, identifier, final in
        guard let context, let id, let generation = UUID(uuidString: String(cString: id)) else { return }
        let token = UInt(bitPattern: context)
        let request = FindRequest(generation: generation, quote: quote != 0)
        DispatchQueue.main.async {
            guard let browser = NativeHostedPages.running[token], !browser.closing, browser.findRequest == request else { return }
            browser.delegate?.browser(browser, didFindMatches: Int(count), activeMatch: Int(active), generation: generation,
                                      quote: request.quote, identifier: Int(identifier), finalUpdate: final != 0)
        }
    }

    open func setFocused(_ focused: Bool) {
        guard !isClosed, !closing, viewportVisible, let native,
              let contents = native.api.contents(native.page) else { return }
        _ = native.api.focus(contents, focused ? 1 : 0)
    }


    public func setAudioMuted(_ muted: Bool) {
        guard !isWindowless else { return }
        guard !isClosed, !closing else { return }
        audioMuteChoice = muted
        if let native { _ = native.api.setAudioMuted?(native.page, muted ? 1 : 0) }
    }

    public func isAudioMuted() -> Bool {
        guard let native else { return false }
        return native.api.audioMuted?(native.page) == 1
    }

    public func exitFullscreen() {
        guard !isClosed, let native, let contents = native.api.contents(native.page) else { return }
        _ = native.api.exitFullscreen?(contents)
    }

    open func sslStatus() -> CraSSLStatus? {
        guard !isClosed, let native else { return nil }
        return native.api.sslStatus(of: native.page)
    }

    open func sendDevToolsMethod(_ method: String, params: String,
                                   completion: @escaping (String?, String?) -> Void) {
        if isWindowless {
            sendWindowlessProtocol(method, params: params, completion: completion)
            return
        }
        if method == "Emulation.setPageScaleFactor" {
            struct PageScale: Decodable { let pageScaleFactor: Double }
            guard let value = try? JSONDecoder().decode(PageScale.self, from: Data(params.utf8)) else {
                completion(nil, #"{"code":-32602,"message":"invalid page scale parameters"}"#)
                return
            }
            guard !closing, !isClosed, !isSpare, let native,
                  native.api.setPageScale?(native.page, value.pageScaleFactor) == 1 else {
                completion(nil, #"{"code":-32000,"message":"page scale is unavailable"}"#)
                return
            }
            completion("{}", nil)
            return
        }
        if method == "Cra.mediaSession" {
            guard !closing, !isClosed, !isSpare, !NativeHostedPages.stopping,
                  let native, let mediaSession = native.api.mediaSession else {
                completion(nil, "page media session is unavailable")
                return
            }
            let reply = mediaSession.send(params, on: native.page)
            completion(reply.result, reply.error)
            return
        }
        if method == "Page.captureScreenshot" {
            captureScreenshot(params: params, completion: completion)
            return
        }
        if let command = NativeHostedTranslation.Command(rawValue: method) {
            guard !closing, !isClosed, !isSpare, hasCommittedLoad, !NativeHostedPages.stopping,
                  let native, let translation = native.api.translation else {
                completion(nil, #"{"code":-32000,"message":"page translation is unavailable"}"#)
                return
            }
            let reply = translation.send(command, parameters: params, on: native.page)
            completion(reply.result, reply.error)
            return
        }
        guard method == "Cra.getHistory" else {
            completion(nil, #"{"code":-32000,"message":"method unavailable in the Windows Chromium bridge"}"#)
            return
        }
        guard !isIncognito, !isSpare, !isClosed, let native, let history = native.api.history(of: native.page) else {
            completion(nil, #"{"code":-32000,"message":"page history is unavailable"}"#)
            return
        }
        completion(history, nil)
    }

    private func sendWindowlessProtocol(_ method: String, params: String,
                                        completion: @escaping (String?, String?) -> Void) {
        guard !isClosed, !closing, let native, let send = native.api.sendWindowless,
              !method.utf8.contains(0), windowlessCommands.count < 256,
              nextWindowlessCommand < Int32.max else {
            completion(nil, "Windowless Chromium session is unavailable")
            return
        }
        nextWindowlessCommand += 1
        let id = nextWindowlessCommand
        let arguments = params.isEmpty ? "{}" : params
        let accepted = method.withCString { name in
            arguments.withCString { send(native.page, id, name, $0, arguments.utf8.count) }
        }
        guard accepted != 0 else {
            completion(nil, "Unsupported or unavailable windowless Chromium method")
            return
        }
        windowlessCommands[id] = completion
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.windowlessCommands.removeValue(forKey: id)?(nil, "Windowless Chromium method timed out")
        }
    }

    func receiveWindowlessProtocol(_ json: String) {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return }
        func serialized(_ object: Any?) -> String? {
            guard let object = object as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        if let id = message["id"] as? Int32, let reply = windowlessCommands.removeValue(forKey: id) {
            reply(serialized(message["result"]), serialized(message["error"]))
        } else if let event = message["method"] as? String, let params = serialized(message["params"]) {
            devToolsEventHandler?(event, params)
        }
    }

    private func captureScreenshot(params: String, completion: @escaping (String?, String?) -> Void) {
        guard !isSpare, !isClosed, !NativeHostedPages.stopping, let native, let api = native.api.screenshots else {
            completion(nil, #"{"code":-32000,"message":"page screenshot is unavailable"}"#)
            return
        }
        guard pendingScreenshot == nil else {
            completion(nil, #"{"code":-32000,"message":"a page screenshot is already in progress"}"#)
            return
        }
        let pageToken = native.token
        let navigation = navigationStarts
        pendingScreenshot = NativeHostedScreenshots.start(on: native.page, params: params, api: api) {
            [weak self] request, result, error in
            if self?.pendingScreenshot == request { self?.pendingScreenshot = nil }
            if let error {
                completion(nil, error)
                return
            }
            guard let self, let page = self.native, page.token == pageToken,
                  self.navigationStarts == navigation, page.api.contents(page.page) != nil else {
                completion(nil, NativeHostedScreenshots.pageChanged)
                return
            }
            completion(result, nil)
        }
        if pendingScreenshot == nil {
            completion(nil, #"{"code":-32000,"message":"Chromium did not accept the screenshot request"}"#)
        }
    }

    open func evaluate(inIsolatedWorld world: String, params: String,
                         completion: @escaping (String?, String?) -> Void) {
        evaluate(inIsolatedWorld: world, params: params, ifCurrent: { true }, completion: completion)
    }

    public func evaluate(inIsolatedWorld world: String, params: String,
                         ifCurrent: @escaping () -> Bool, completion: @escaping (String?, String?) -> Void) {
        guard world == "cra", !isSpare, !isClosed, !closing, !NativeHostedPages.stopping,
              pendingEvaluations.count < 16, let native, let api = native.api.evaluation else {
            completion(nil, #"{"code":-32000,"message":"page evaluation is unavailable"}"#)
            return
        }
        let pageToken = native.token
        let navigation = navigationStarts
        let current = { [weak self] in
            guard ifCurrent(), let self, !self.isClosed, !self.closing, !NativeHostedPages.stopping else { return false }
            return self.native?.token == pageToken && self.navigationStarts == navigation
        }
        guard current() else { completion(nil, NativeHostedEvaluation.retired); return }
        guard let token = NativeHostedEvaluation.start(on: native.page, params: params, api: api, current: current, complete: {
            [weak self] token, result, error in
            self?.pendingEvaluations.remove(token)
            completion(result, error)
        }) else {
            completion(nil, #"{"code":-32000,"message":"Chromium rejected the page evaluation"}"#)
            return
        }
        pendingEvaluations.insert(token)
    }

    private func cancelEvaluations() {
        let requests = pendingEvaluations
        pendingEvaluations.removeAll()
        for request in requests { NativeHostedEvaluation.cancel(request) }
    }

    private func cancelScreenshot() {
        guard let request = pendingScreenshot else { return }
        pendingScreenshot = nil
        NativeHostedScreenshots.cancel(request)
    }

    public func requestPictureInPicture(automatic: Bool) {
        guard !isWindowless, !isSpare, !isClosed, !closing, let native else { return }
        native.api.requestVideoPictureInPicture?(native.page, automatic ? 1 : 0)
    }

    public func exitPictureInPicture() {
        if let native { native.api.closeVideoPictureInPicture?(native.page, 0) }
    }

    public func closePictureInPicture() {
        if let native { native.api.closeVideoPictureInPicture?(native.page, 1) }
    }

    open func togglePictureInPicturePlayback() {}
    open func skipPictureInPicture(by seconds: Double) {}
    open func seekPictureInPicture(to seconds: Double) {}

    private func updateVideoPictureInPicture(_ state: NativeVideoPictureInPictureState) {
        guard videoPictureInPicture != state else { return }
        let wasActive = isInPictureInPicture
        let wasPlaying = isPictureInPicturePlaying
        videoPictureInPicture = state
        if isInPictureInPicture != wasActive {
            delegate?.browser(self, didChangePictureInPicture: isInPictureInPicture)
        }
        if state != .closed, videoPictureInPicture == state, isPictureInPicturePlaying != wasPlaying {
            delegate?.browser(self, didChangePictureInPicturePlayback: isPictureInPicturePlaying)
        }
    }

    private func command(_ probeKind: String, action: NativePageAction) {
        if let native {
            if native.api.navigate(native.page, action.rawValue, nil) != 0, action != .stop {
                cancelScreenshot()
            }
        } else {
            send(.init(kind: probeKind))
        }
    }

    /// The hosted viewport already follows moves and resizes through its NSView.
    open func notifyMoveOrResizeStarted() {}

    open func close() {
        guard !closing, !isClosed else { return }
        if let pendingProfile {
            self.pendingProfile = nil
            NativeProfileLoads.cancel(pendingProfile)
            finishClose()
            return
        }
        if let native {
            // Chromium may cancel the request through beforeunload.
            if isWindowless { closing = true }
            native.api.close(native.page)
            return
        }
        closing = true
        if let transport {
            transport.armCloseTimeout()
            send(.init(kind: "close"))
        } else {
            finishClose()
        }
    }

    private func start() {
        guard !NativeHostedPages.stopping else { finishClose(); return }
        if let api = NativeHostedPages.api {
            if let profilePath {
                guard let folder = NativeProfileFolder.leaf(for: profilePath, under: api.root) else {
                    finishClose()
                    return
                }
                pendingProfile = NativeProfileLoads.start(folder: folder, ensure: api.ensureProfile,
                                                          release: api.releaseProfile) { loaded in
                    self.pendingProfile = nil
                    guard loaded, !self.isClosed, !NativeHostedPages.stopping else {
                        self.finishClose()
                        return
                    }
                    self.startNative(api, profileFolder: folder)
                    if self.isCreated && !self.isSpare { self.navigate() }
                }
                if pendingProfile == nil { finishClose() }
            } else {
                startNative(api, profileFolder: nil)
            }
            return
        }
        guard !isWindowless, let config = PageProbe.configuration, config.owns(profilePath) else { finishClose(); return }
        let folder = config.root.appendingPathComponent("Page-\(UUID().uuidString)", isDirectory: true)
        let files = FileManager.default
        directory = folder
        do {
            for component in ["commands", "events", "profile"] {
                try files.createDirectory(at: folder.appendingPathComponent(component), withIntermediateDirectories: true)
            }
            guard let child = PageTransport(helper: config.helper, directory: folder, port: config.port) else {
                finishClose()
                return
            }
            transport = child
            PageProbe.running[ObjectIdentifier(self)] = self
        } catch { finishClose() }
    }

    private func send(_ command: PageCommand) {
        guard let directory, transport?.isRunning == true else { return }
        sequence += 1
        let name = String(format: "%012d.json", sequence)
        let destination = directory.appendingPathComponent("commands").appendingPathComponent(name)
        try? JSONEncoder().encode(command).write(to: destination, options: .atomic)
    }

    private func navigate() {
        guard let url = requestedURL else { return }
        requestedURL = nil
        let history = pendingHistory
        pendingHistory = nil
        if let native {
            if let history {
                let count = native.api.restore(history, at: url, on: native.page)
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isClosed else { return }
                    self.delegate?.browser(self, didRestoreHistoryEntries: count,
                                           error: count > 0 ? nil : "saved Chromium history is unavailable")
                }
                if count > 0 {
                    cancelScreenshot()
                    return
                }
            }
            if url.withCString({ native.api.navigate(native.page, NativePageAction.load.rawValue, $0) }) != 0 {
                cancelScreenshot()
            }
        } else {
            send(.init(kind: "load", url: url))
        }
    }

    private func startNative(_ api: NativeHostedPageAPI, profileFolder: String?) {
        let handle = isWindowless
            ? api.createWindowlessPage(profileFolder: profileFolder)
            : api.createPage(profileFolder: profileFolder, incognito: isIncognito)
        guard let page = handle else {
            finishClose()
            return
        }
        if !bindNativePage(page, api: api) {
            api.close(page)
            api.release(page)
            finishClose()
        }
    }

    func ownsNativePage(_ page: OpaquePointer) -> Bool { native?.page == page }

    func adoptNativePage(_ page: OpaquePointer, api: NativeHostedPageAPI, originalFolder: String, incognito: Bool) -> Bool {
        let folder: String?
        if let profilePath { folder = NativeProfileFolder.leaf(for: profilePath, under: api.root) }
        else { folder = "Default" }
        guard !isWindowless, native == nil, transport == nil, pendingProfile == nil, !isSpare, !isClosed, !closing,
              requestedURL == nil, isIncognito == incognito, folder == originalFolder else { return false }
        return bindNativePage(page, api: api)
    }

    private func bindNativePage(_ page: OpaquePointer, api: NativeHostedPageAPI) -> Bool {
        guard let contents = api.contents(page) else { return false }
        NativeHostedPages.nextToken += 1
        let token = NativeHostedPages.nextToken
        native = (api, page, token)
        NativeHostedPages.running[token] = self
        guard api.observe(page, UnsafeMutableRawPointer(bitPattern: token), NativeHostedPages.observer) != 0 else {
            NativeHostedPages.running.removeValue(forKey: token)
            native = nil
            return false
        }
        isCreated = true
        if isWindowless {
            guard api.observeWindowless?(page, UnsafeMutableRawPointer(bitPattern: token),
                                        NativeHostedPages.windowlessMessage) == 1 else {
                _ = api.observe(page, nil, nil)
                NativeHostedPages.running.removeValue(forKey: token)
                native = nil
                isCreated = false
                return false
            }
            return true
        }
        probeBackgroundColor()
        if let audioMuteChoice { _ = api.setAudioMuted?(page, audioMuteChoice ? 1 : 0) }
        reportsMediaSession = api.mediaSession?.watch(page, token: token) == true
        if !isSpare {
            api.downloads.watch(page, token: token)
            api.translation?.watch(page, token: token)
        }
        _ = api.setLinkDrop?(page, UnsafeMutableRawPointer(bitPattern: token), NativeHostedPages.linkDrop)
        releaseHistoryBinding = NativeHostedPages.historyBinding?(view, contents, api.module)
        view.runFocusedEdit = { [weak self] command in
            guard let self, viewportVisible, !closing, !isClosed, let native,
                  let contents = native.api.contents(native.page), let edit = native.api.edit else { return false }
            return edit(contents, command) != 0
        }
        view.startViewportUpdates { [weak self] in self?.syncViewport() }
        return true
    }

    func stopNativePage() {
        guard let native else { return }
        self.native = nil
        isAudible = false
        cancelScreenshot()
        cancelEvaluations()
        NativeHostedPages.running.removeValue(forKey: native.token)
        if isWindowless {
            _ = native.api.observe(native.page, nil, nil)
            native.api.release(native.page)
            let commands = windowlessCommands
            windowlessCommands.removeAll()
            for reply in commands.values { reply(nil, "Windowless Chromium page closed") }
            reportClose()
            return
        }
        native.api.downloads.unwatch(native.token)
        let contents = native.api.contents(native.page)
        if let contents {
            if reportsMediaSession { native.api.mediaSession?.unwatch(native.page) }
            _ = native.api.observe(native.page, nil, nil)
            native.api.translation?.unwatch(native.page)
            _ = native.api.setLinkDrop?(native.page, nil, nil)
            releaseHistoryBinding?(true)
            _ = native.api.detach(contents)
        } else {
            releaseHistoryBinding?(false)
        }
        reportsMediaSession = false
        releaseHistoryBinding = nil
        view.stopViewportUpdates()
        view.runFocusedEdit = nil
        viewportParent = nil
        viewportBounds = nil
        viewportVisible = false
        native.api.release(native.page)
        reportClose()
    }

    func routeNativeLinkDrop(url: String, title: String, x: Float, y: Float) -> Bool {
        guard native != nil, viewportVisible, !isSpare, !closing, !isClosed else { return false }
        let bounds = view.bounds
        let point = NSPoint(x: bounds.minX + CGFloat(x),
                            y: view.isFlipped ? bounds.minY + CGFloat(y) : bounds.maxY - CGFloat(y))
        guard bounds.contains(point) else { return false }
        return delegate?.browser(self, acceptsDroppedLink: url, title: title, at: view.convert(point, to: nil)) ?? false
    }

    func receiveNativeMediaSession(state: Int32, controllable: Bool) {
        guard reportsMediaSession, !isSpare, !closing, !isClosed, !NativeHostedPages.stopping else { return }
        if state == -1 {
            delegate?.browserDidChangeMediaSessionCall(self)
        } else if let state = CraMediaSessionState(rawValue: Int(state)) {
            delegate?.browser(self, didChangeMediaSessionState: state, controllable: controllable)
        }
    }

    func receiveNativeTranslation(address: String, state: String?) {
        guard native != nil, !closing, !isClosed, !isSpare, hasCommittedLoad, currentURL == address else { return }
        if let state { delegate?.browser(self, didChangeTranslateState: state) }
        else { delegate?.browserRequestsPageTranslation(self) }
    }

    func receiveNative(_ event: NativeHostedPageEvent) {
        guard native != nil else { return }
        func emit(_ kind: String, value: String? = nil, status: Int? = nil,
                  loading: Bool? = nil) {
            receive(PageEvent(kind: kind, value: value, status: status, loading: loading,
                              back: event.canBack, forward: event.canForward, first: nil))
        }

        switch event.kind {
        case .beganNavigation:
            navigationStarts += 1
            cancelScreenshot()
            cancelEvaluations()
            lastFinish = nil
            emit("navigate", value: event.url)
        case .blockedPopupsChanged:
            if !isSpare && !closing && !isClosed, let native, let popups = native.api.blockedPopups(of: native.page) {
                delegate?.browser(self, didChangeBlockedPopups: popups.ids, urls: popups.urls)
            }
        case .backgroundColorChanged:
            if !isSpare && !closing && !isClosed {
                let hex = event.status < 0 ? "" : String(format: "#%06X", UInt32(event.status))
                delegate?.browser(self, didReportBackgroundColor: hex)
            }
        case .beganLoading: emit("loading", loading: true)
        case .committed:
            emit("url", value: event.url)
            if native != nil { emit("commit") }
            if native != nil, let title = event.title { emit("title", value: title) }
        case .changedTitle: emit("title", value: event.title)
        case .stoppedLoading: emit("loading", loading: false)
        case .finished: emit("finish", value: event.url, status: Int(event.status))
        case .failed: emit("error", value: event.url, status: Int(event.status))
        case .closed:
            closedByPage = event.status != 0
            stopNativePage()
        case .fullscreenChanged:
            delegate?.browser(self, didChangeFullscreen: event.status != 0)
        case .exclusiveAccessChanged:
            if let notice = CraExclusiveAccessNotice(rawValue: Int(event.status >> 1)) {
                delegate?.browser(self, exclusiveAccessNotice: notice, force: event.status & 1 != 0)
            }
        case .newTabRequested:
            if let url = event.url {
                delegate?.browser(self, requestsNewTabWithURL: url, inBackground: event.status != 0)
            }
        case .linkWindowRequested:
            if let url = event.url, let kind = CraLinkWindow(rawValue: Int(event.status)) {
                delegate?.browser(self, requestsWindowWithURL: url, kind: kind)
            }
        case .audibleChanged:
            let audible = event.status != 0
            if isAudible != audible {
                isAudible = audible
                delegate?.browser(self, didChangeAudible: audible)
            }
        case .devToolsChanged:
            reportDevTools(opened: event.status != 0)
        case .mediaCaptureChanged:
            delegate?.browser(self, didChangeMediaCapture: event.status != 0)
        case .soundPlayingChanged:
            delegate?.browser(self, didChangeSoundPlaying: event.status != 0)
        case .videoPictureInPictureChanged:
            if let state = NativeVideoPictureInPictureState(rawValue: event.status) {
                updateVideoPictureInPicture(state)
            }
        }
        if native != nil, canGoBack != event.canBack || canGoForward != event.canForward {
            emit("loading", loading: isLoading)
        }
    }

    private func syncViewport() {
        guard !updatingViewport, let native, let page = native.api.contents(native.page) else { return }
        updatingViewport = true
        defer { updatingViewport = false }

        let window = view.window
        let parent = window?.nativeWindowHandle
        if viewportParent != parent {
            if viewportParent != nil { _ = native.api.detach(page) }
            viewportParent = nil
            viewportBounds = nil
            viewportVisible = false
        }

        guard !isSpare, let window, let parent, window.isVisible,
              view.visibleRect == view.bounds,
              let bounds = NativeViewportBounds(rect: view.convert(view.bounds, to: nil),
                                                windowHeight: window.frame.height,
                                                scale: window.backingScaleFactor) else {
            if viewportVisible { _ = native.api.show(page, 0); viewportVisible = false }
            return
        }
        if viewportParent == nil {
            guard native.api.attach(page, parent, bounds.x, bounds.y, bounds.width, bounds.height) != 0 else { return }
            viewportParent = parent
            viewportBounds = bounds
        } else if viewportBounds != bounds {
            guard native.api.resize(page, bounds.x, bounds.y, bounds.width, bounds.height) != 0 else {
                _ = native.api.detach(page)
                viewportParent = nil
                viewportVisible = false
                return
            }
            viewportBounds = bounds
        }
        if !viewportVisible { viewportVisible = native.api.show(page, 1) != 0 }
    }

    fileprivate func pump() {
        guard let directory else { return }
        let files = FileManager.default
        let events = directory.appendingPathComponent("events", isDirectory: true)
        let pending = (try? files.contentsOfDirectory(at: events, includingPropertiesForKeys: nil)) ?? []
        for path in pending.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: path), let event = try? JSONDecoder().decode(PageEvent.self, from: data) else { continue }
            try? files.removeItem(at: path)
            receive(event)
        }
        if isCreated && !isClosed && !closing {
            if let pixels = transport?.latestPixels() { view.setPixels(pixels) }
            let size = ViewSize(width: Int(min(CGFloat(CraCefFrameMaxWidth), max(1, view.bounds.width.rounded()))),
                                height: Int(min(CGFloat(CraCefFrameMaxHeight), max(1, view.bounds.height.rounded()))),
                                visible: !isSpare && view.window?.isVisible == true && !view.isHiddenOrHasHiddenAncestor)
            if lastSize != size {
                lastSize = size
                send(.init(kind: "size", width: size.width, height: size.height, visible: size.visible))
            }
        }
        if transport?.isRunning != true { finishClose() }
    }

    private func receive(_ state: PageEvent) {
        let value = state.value ?? ""
        switch state.kind {
        case "created":
            testedEngineVersion = state.value
            isCreated = true
            if !closing {
                transport?.clearStartupTimeout()
                navigate()
            }
        case "closed":
            testedNativeClose = true
            if !closing { transport?.armCloseTimeout() }
            reportClose()
        case "navigate":
            navigatingURL = value
            if hasCommittedLoad {
                hasCommittedLoad = false
                delegate?.browser(self, didChangeCommittedLoad: false)
            }
            if state.first == true {
                navigationStarts += 1
                // Taking a spare can replace its blank document during one continuous CEF loading
                // interval. OnBeforeBrowse still identifies the new main-frame navigation.
                if !isLoading && !isSpare {
                    isLoading = true
                    delegate?.browser(self, didChangeLoading: true, canGoBack: canGoBack, canGoForward: canGoForward)
                }
            }
        case "title":
            currentTitle = value
            delegate?.browser(self, didChangeTitle: value)
            reportFinish()
        case "url":
            currentURL = value
            delegate?.browser(self, didChangeURL: value)
        case "loading":
            if isSpare { return }
            isLoading = state.loading == true
            canGoBack = state.back == true
            canGoForward = state.forward == true
            delegate?.browser(self, didChangeLoading: isLoading, canGoBack: canGoBack, canGoForward: canGoForward)
            if !isLoading { reportFinish() }
        case "commit":
            hasCommittedLoad = true
            currentTitle = ""
            delegate?.browser(self, didChangeCommittedLoad: true)
        case "finish":
            lastFinish = (value, state.status ?? 0)
            if !currentTitle.isEmpty { reportFinish() }
        case "error":
            delegate?.browser(self, didFailLoadingURL: value, errorCode: state.status ?? 0)
        default: break
        }
    }

    private func reportFinish() {
        guard let lastFinish else { return }
        self.lastFinish = nil
        delegate?.browser(self, didFinishLoadingURL: lastFinish.url, title: currentTitle, statusCode: lastFinish.status)
    }

    private func reportClose() {
        guard !isClosed else { return }
        isClosed = true
        if countsAsHostedBrowser { CraBrowser.openCount -= 1 }
        updateVideoPictureInPicture(.closed)
        view.setPixels(nil)
        delegate?.browserDidClose(self)
    }

    private func finishClose() {
        reportClose()
        transport = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        PageProbe.running.removeValue(forKey: ObjectIdentifier(self))
    }
}

final class WindowsPageView: NSView {
    @MainActor fileprivate var runFocusedEdit: ((Int32) -> Bool)?
    // Values correspond to CraFocusedPageEdit in the viewport ABI.
    private static let editCommands: [String: Int32] = [
        "undo:": 1, "redo:": 2, "cut:": 3, "copy:": 4, "paste:": 5,
        "pasteAndMatchStyle:": 6, "delete:": 7, "selectAll:": 8
    ]
    @MainActor override func acceptsAction(named name: String) -> Bool {
        Self.editCommands[name] != nil && runFocusedEdit?(0) == true
    }
    @MainActor override func performAction(named name: String, sender: AnyObject?) -> Bool {
        guard let command = Self.editCommands[name] else { return false }
        return runFocusedEdit?(command) == true
    }

    private var pixels: PagePixels?
    @MainActor private var updateViewport: (() -> Void)?
    @MainActor private weak var presentationWindow: NSWindow?
    @MainActor private var presentationObserver: UUID?

    override var isHidden: Bool {
        didSet { if oldValue != isHidden { updateViewportNow() } }
    }

    override func setFrameOrigin(_ origin: NSPoint) {
        let old = frame.origin
        super.setFrameOrigin(origin)
        if frame.origin != old { updateViewportNow() }
    }

    override func setFrameSize(_ size: NSSize) {
        let old = frame.size
        super.setFrameSize(size)
        if frame.size != old { updateViewportNow() }
    }

    override func setBoundsOrigin(_ origin: NSPoint) {
        let old = bounds.origin
        super.setBoundsOrigin(origin)
        if bounds.origin != old { updateViewportNow() }
    }

    override func setBoundsSize(_ size: NSSize) {
        let old = bounds
        super.setBoundsSize(size)
        if bounds != old { updateViewportNow() }
    }

    override func viewDidMoveToSuperview() {
        updateViewportNow()
    }

    private func updateViewportNow() {
        MainActor.assumeIsolated { updateViewport?() }
    }

    @MainActor
    override func viewDidMoveToWindow() {
        observePresentation()
        updateViewport?()
    }

    @MainActor
    func startViewportUpdates(_ update: @escaping () -> Void) {
        updateViewport = update
        viewDidMoveToWindow()
    }

    @MainActor
    func stopViewportUpdates() {
        updateViewport = nil
        observePresentation()
    }

    @MainActor
    private func observePresentation() {
        if let presentationObserver { presentationWindow?.removePlatformPresentationObserver(presentationObserver) }
        presentationObserver = nil
        presentationWindow = nil
        if updateViewport != nil, let window {
            presentationWindow = window
            presentationObserver = window.addPlatformPresentationObserver(focusedResponder: { [weak self] in
                guard let self, runFocusedEdit?(0) == true else { return nil }
                return self
            }) { [weak self] in self?.updateViewport?() }
        }
    }

    @MainActor
    fileprivate func setPixels(_ frame: PagePixels?) {
        pixels = frame
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pixels else { return }
        NSGraphicsContext.current?.cgContext.drawWindowsBGRA(pixels.data, width: pixels.width, height: pixels.height, in: bounds)
    }
}
#endif
