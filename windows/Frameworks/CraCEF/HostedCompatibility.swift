#if os(Windows)
import AppKit
import Foundation

@MainActor
public func craAttachChildWindow(_ parent: NSWindow, _ child: NSWindow, ordered place: NSWindow.OrderingMode) -> String? {
    parent.addChildWindow(child, ordered: place)
    child.orderFront(nil)
    return nil
}

extension CraCEFRuntime {
    private static var processEventHandler: ((String, String, String?) -> Void)?
    private static var appLinkHandler: ((CraBrowser, String, Bool) -> Bool)?
    private static var viewSourceHandler: ((CraBrowser, String) -> Void)?
    private static var pageWindowStartHandler: ((NSSize) -> NSRect)?
    private static var downloadDestinationHandler: ((String?, String, @escaping (String?) -> Void) -> Void)?
    private static var browserDevToolsEventHandler: ((String, String, String?) -> Void)?

    public static func responds(to selector: Selector) -> Bool {
        switch selector {
        case Selector("setContentBlockingPausedHosts:"),
             Selector("uninstallExtension:profilePath:"):
            return true
        case Selector("linkHandlersForProfile:"),
             Selector("removeLinkHandler:url:blocked:profilePath:"):
            return supportsLinkHandlers
        default:
            return false
        }
    }

    public static var holdsSecureInput: Bool { false }
    public static var pageWindowsReadout: String { "shown=0 away=0 animated=0" }
    public static var pageHostBrowserViewReadout: String { "no engine" }

    nonisolated public static func isExtensionWindow(_ window: NSWindow) -> Bool { false }
    nonisolated public static func isPageWindow(_ window: NSWindow) -> Bool { false }

    public static func setPageHostBrowserViewsHidden(_ hidden: Bool) {}
    public static func reuseRendererInsideExitNotice() {}
    public static func runNextPageMenuCommand(_ name: String) -> Bool { false }

    public static func loadSystemProfile(_ completion: @escaping (String) -> Void) {
        completion("unavailable")
    }

    public static func spikeChromeWindow(withURL url: String, handler: @escaping (NSWindow) -> Void) {}

    public static func setProcessEventHandler(_ handler: @escaping (String, String, String?) -> Void) {
        processEventHandler = handler
    }

    public static func setAppLinkHandler(_ handler: @escaping (CraBrowser, String, Bool) -> Bool) {
        appLinkHandler = handler
    }

    public static func appLinkInitiatingOrigin() -> String? { nil }
    public static func appLinkOriginIsRememberable() -> Bool { false }
    public static func appLinkAllowedWithoutAsking() -> Bool { false }

    public static func setViewSourceHandler(_ handler: @escaping (CraBrowser, String) -> Void) {
        viewSourceHandler = handler
    }

    public static func setPageWindowStartHandler(_ handler: @escaping (NSSize) -> NSRect) {
        pageWindowStartHandler = handler
    }

    public static func floatOverFullScreenSpaces(_ window: NSWindow) {}

    public static func setManagedExtensionIDs(_ idsByProfile: [String: [String]]) {}
    public static func setSharedExtensionStorage(_ homes: [String: [String: Any]]) {}

    public static func installWebStoreExtension(_ extensionID: String, manifest manifestJSON: String,
                                                profilePath: String?,
                                                completion: @escaping (String?) -> Void) {
        completion("Web Store extension installation is unavailable on Windows")
    }

    public static func pageHostTabAnimations() -> Int { 0 }
    public static func debugFreeWhileDefaultZoneMoves() -> String { "unavailable" }

    public static func setChromeHosting(_ enabled: Bool) {}

    public static func setDocumentStartScript(_ script: String, isolatedScript: String, world: String) {
        setHostedDocumentStartScript(isolatedScript, world: world)
    }

    nonisolated public static func setBundledNetworkRulesExpected(_ expected: Bool) {}
    nonisolated public static func synchronizeBundledNetworkFilter() {}

    public static func setEnabledFeatures(_ features: [String]) {}

    public static func setDownloadDestinationHandler(
        _ handler: @escaping (String?, String, @escaping (String?) -> Void) -> Void
    ) {
        downloadDestinationHandler = handler
    }

    public static func setBrowserDevToolsEventHandler(_ handler: ((String, String, String?) -> Void)?) {
        browserDevToolsEventHandler = handler
    }

    public static func quitMessageLoop() {}
    public static func closeAllBrowsersAndQuit() {}
}
#endif
