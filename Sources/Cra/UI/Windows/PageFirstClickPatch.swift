import AppKit
#if os(macOS)
import ObjectiveC
#elseif os(Windows)
import CraCEF
import WinSDK
#endif

/// PageFirstClick's AppKit side (the rule is CraCore's): Chromium's page view (RenderWidgetHostViewCocoa) gets
/// `acceptsFirstMouse:` replaced once, so the click that brings Cra forward from behind another app only does that, as
/// in Arc (#947). Any other click gets Chromium's own answer.
@MainActor
enum PageFirstClickPatch {
    private static var installed = false
    /// When Cra last became active, on the uptime clock NSEvent.timestamp uses.
    nonisolated(unsafe) private static var activatedAt: Double?
    #if os(macOS)
    private typealias FirstMouseIMP = @convention(c) (AnyObject, Selector, NSEvent?) -> Bool
    #endif

    /// Whether `event`, a click a view of Cra's was handed, is the one that brought Cra forward from behind another app
    /// (PageFirstClick, #1015). A view that doesn't take the first mouse only gets that click once macOS has made Cra
    /// active, so it is the click made no later than that moment. A click handed over while Cra isn't active (a test's,
    /// posted to a copy kept in the background) is left alone, and so is one a test posted (`TestGesture.posted`), which
    /// AppKit activates a background copy for after the click's timestamp.
    static func broughtCraForward(_ event: NSEvent) -> Bool {
        !TestGesture.posted(event)
            && NSApp.isActive && PageFirstClick.broughtCraForward(craIsActive: true, clickedAt: event.timestamp, activatedAt: activatedAt)
    }

    /// Whether the click a view is asked to take first (`acceptsFirstMouse`) is the one bringing Cra forward: Cra isn't
    /// active yet, or became active for it. One made while another of Cra's windows has the keys, a Peek's, isn't (#1124).
    static func bringsCraForward(_ event: NSEvent?) -> Bool {
        PageFirstClick.broughtCraForward(craIsActive: NSApp.isActive,
                                         clickedAt: event?.timestamp ?? ProcessInfo.processInfo.systemUptime, activatedAt: activatedAt)
    }

    static func install() {
        guard !installed else { return }
        installed = true
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            activatedAt = ProcessInfo.processInfo.systemUptime
        }
        #if os(macOS)
        let sel = #selector(NSView.acceptsFirstMouse(for:))
        guard let cls = NSClassFromString("RenderWidgetHostViewCocoa"), let method = class_getInstanceMethod(cls, sel),
              let types = method_getTypeEncoding(method) else {
            return CraLog.note("page first click: no RenderWidgetHostViewCocoa to answer for")
        }
        let chromium = unsafeBitCast(method_getImplementation(method), to: FirstMouseIMP.self)
        let block: @convention(block) (AnyObject, NSEvent?) -> Bool = { view, event in
            let answer = chromium(view, sel, event)
            guard Thread.isMainThread else { return answer }
            return MainActor.assumeIsolated {
                // A click a test posted (to a copy kept behind other apps, never active) brings nothing forward: it gets
                // Chromium's answer, as a sidebar row's does (`broughtCraForward`). Taken for the click that brought Cra
                // forward, every scenario's click on a page went nowhere unless the copy happened to be in front.
                if let event, TestGesture.posted(event) { return answer }
                return PageFirstClick.reachesPage(craIsActive: NSApp.isActive, clickedAt: event?.timestamp, activatedAt: activatedAt,
                                                  chromiumAnswer: answer)
            }
        }
        // Replaces the class's own, or adds one over the inherited (whose code `chromium` holds).
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), types)
        #elseif os(Windows)
        // WM_MOUSEACTIVATE arrives before Windows activates the top-level window.
        // Within Cra, including a click across its windows, keep Chromium's answer.
        typealias FirstMouse = @convention(c) () -> Int32
        typealias Configure = @convention(c) (FirstMouse?) -> Int32
        guard let module = CraWindowsBrowserHost.chromeModule,
              let address = GetProcAddress(module, "CraConfigureHostedFirstMouse") else {
            return CraLog.note("page first click: missing Windows viewport hook")
        }
        let configure = unsafeBitCast(address, to: Configure.self)
        guard configure({
            MainActor.assumeIsolated {
                PageFirstClick.reachesPage(craIsActive: NSApp.isActive, clickedAt: nil,
                                           activatedAt: nil, chromiumAnswer: true) ? 1 : 0
            }
        }) != 0 else {
            return CraLog.note("page first click: could not register Windows viewport hook")
        }
        CraWindowsBrowserHost.whenStopping { _ = configure(nil) }
        #endif
    }
}
