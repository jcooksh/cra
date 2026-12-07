import Foundation
import WinHost

@preconcurrency @MainActor
public protocol NSApplicationDelegate: AnyObject {
    func applicationWillFinishLaunching(_ notification: Notification)
    func applicationDidFinishLaunching(_ notification: Notification)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
    func applicationWillBecomeActive(_ notification: Notification)
    func applicationDidBecomeActive(_ notification: Notification)
    func applicationWillResignActive(_ notification: Notification)
    func applicationDidResignActive(_ notification: Notification)
    func applicationWillTerminate(_ notification: Notification)
}

public extension NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {}
    func applicationDidFinishLaunching(_ notification: Notification) {}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    func applicationWillBecomeActive(_ notification: Notification) {}
    func applicationDidBecomeActive(_ notification: Notification) {}
    func applicationWillResignActive(_ notification: Notification) {}
    func applicationDidResignActive(_ notification: Notification) {}
    func applicationWillTerminate(_ notification: Notification) {}
}

@preconcurrency @MainActor
public var NSApp: NSApplication! { NSApplication.shared }

@preconcurrency @MainActor
public final class NSApplication: NSObject {
    public enum TerminateReply: UInt {
        case terminateCancel = 0
        case terminateNow = 1
        case terminateLater = 2
    }

    public enum RequestUserAttentionType: UInt, Sendable {
        case criticalRequest = 0
        case informationalRequest = 10
    }

    public nonisolated static let willFinishLaunchingNotification = Notification.Name("NSApplicationWillFinishLaunchingNotification")
    public nonisolated static let didFinishLaunchingNotification = Notification.Name("NSApplicationDidFinishLaunchingNotification")
    public nonisolated static let willTerminateNotification = Notification.Name("NSApplicationWillTerminateNotification")
    public static let shared = NSApplication()
    @_spi(WindowsHosting) public var allowsHostedActivation: ((_ alreadyActive: Bool) -> Bool)?
    public weak var delegate: (any NSApplicationDelegate)?
    public enum ActivationPolicy: Int { case regular, accessory }
    public internal(set) var isHidden = false
    var currentPolicy: ActivationPolicy = .regular
    weak var keyBeforeHiding: NSWindow?
    public private(set) var currentEvent: NSEvent?
    private var postedEvents: [NSEvent] = []
    private var postedEventPending = false

    #if os(Windows)
    public nonisolated static let appearanceDidChangeNotification = Notification.Name("NSApplicationAppearanceDidChange")
    @_spi(WindowsHosting) public nonisolated static let reduceMotionDidChangeNotification =
        Notification.Name("NSApplicationReduceMotionDidChange")

    public var appearance: NSAppearance? {
        didSet {
            notifyAppearanceChange(from: oldValue ?? systemAppearance)
        }
    }
    public private(set) var systemAppearance = NSAppearance.light
    public var effectiveAppearance: NSAppearance { appearance ?? systemAppearance }
    private var appearanceRefreshQueued = false
    private var systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    public func refreshSystemAppearance() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion != systemReduceMotion {
            systemReduceMotion = reduceMotion
            NotificationCenter.default.post(name: Self.reduceMotionDidChangeNotification, object: self)
        }
        let dark = craReadSystemDarkAppearance()
        guard dark >= 0 else { return }
        let next = dark == 0 ? NSAppearance.light : NSAppearance.dark
        guard next != systemAppearance else { return }
        let previous = effectiveAppearance
        systemAppearance = next
        notifyAppearanceChange(from: previous)
    }

    func scheduleSystemAppearanceRefresh() {
        guard !appearanceRefreshQueued else { return }
        appearanceRefreshQueued = true
        DispatchQueue.main.async { [self] in
            appearanceRefreshQueued = false
            refreshSystemAppearance()
        }
    }

    private func notifyAppearanceChange(from previous: NSAppearance) {
        guard previous != effectiveAppearance else { return }
        NSAppearance.setDrawingDefault(effectiveAppearance)
        NotificationCenter.default.post(name: Self.appearanceDidChangeNotification, object: self,
                                        userInfo: ["previousAppearance": previous])
    }

    /// Sets the icon on existing and future HWNDs owned by the application thread.
    public var applicationIconImage: NSImage! {
        get { selectedIcon ?? defaultApplicationIcon }
        set {
            if let image = newValue, image !== defaultApplicationIcon {
                guard let large = Self.makeIcon(image, small: false) else { return }
                guard let small = Self.makeIcon(image, small: true) else {
                    craDestroyWindowIcon(large)
                    return
                }
                craSetApplicationIcons(large, small)
                selectedIcon = image
            } else {
                craSetApplicationIcons(nil, nil)
                selectedIcon = nil
            }
        }
    }

    private var selectedIcon: NSImage?
    private lazy var defaultApplicationIcon = NSImage(size: NSSize(width: 64, height: 64))

    static func makeIcon(_ image: NSImage, small: Bool, tint: UInt32? = nil) -> UnsafeMutableRawPointer? {
        let dimensions = craApplicationIconSize(small ? 1 : 0)
        let width = Int(dimensions.width), height = Int(dimensions.height)
        guard image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let ratio = min(CGFloat(width) / image.size.width, CGFloat(height) / image.size.height)
        let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let origin = NSPoint(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(origin: origin, size: size))
        guard let data = bitmap.bitmapData else { return nil }
        if let tint {
            let red = UInt16(tint & 255), green = UInt16(tint >> 8 & 255), blue = UInt16(tint >> 16 & 255)
            for row in 0..<height {
                for column in 0..<width {
                    let pixel = data.advanced(by: row * bitmap.bytesPerRow + column * 4)
                    let alpha = UInt16(pixel[3])
                    pixel[0] = UInt8((red * alpha + 127) / 255)
                    pixel[1] = UInt8((green * alpha + 127) / 255)
                    pixel[2] = UInt8((blue * alpha + 127) / 255)
                }
            }
        }
        return craCreateWindowIcon(data, dimensions.width, dimensions.height, UInt32(bitmap.bytesPerRow))
    }
    #endif

    private enum Termination {
        case idle, asking, waiting, waitingForBrowser, accepted
    }

    private var termination = Termination.idle
    private var hostedBrowserQuit: (@MainActor () -> Bool)?
    private var launched = false
    private var running = false
    var hostedWindows: [UnsafeMutableRawPointer: NSWindow] = [:]
    struct WindowReference {
        weak var window: NSWindow?
    }
    var knownWindows: [WindowReference] = []
    weak var lastMainWindow: NSWindow?
    var modalSessions: [ModalWindowSession] = []
    let modalInputBlocks = WindowInputBlocks()
    var lastReportedActivation = false
    var activationCheckPending = false
    var occlusionCheckPending = false

    public var mainMenu: NSMenu? {
        didSet {
            for window in windows { window.platformHost?.setApplicationMenu(mainMenu) }
        }
    }
    public var windowsMenu: NSMenu?
    public var helpMenu: NSMenu?


    private override init() {
        super.init()
        #if os(Windows)
        craEnsurePerMonitorDpiAwareness()
        #endif
    }

    func withCurrentEvent<Result>(_ event: NSEvent, perform: () -> Result) -> Result {
        let previous = currentEvent
        currentEvent = event
        defer { currentEvent = previous }
        return perform()
    }

    /// Offers a focused hosted-page shortcut to AppKit without dispatching a
    /// declined key to an AppKit responder. Chromium already owns delivery.
    public func performHostedKeyEquivalent(_ incoming: NSEvent) -> Bool {
        guard incoming.type == .keyDown, let window = incoming.window,
              window === keyWindow, window.isVisible else { return false }
        return withCurrentEvent(incoming) {
            guard let event = NSEvent.filterLocal(incoming) else { return true }
            guard event.type == .keyDown, event.window === window else { return false }
            return window.platformHost?.performMenuEquivalent(event) == true
        }
    }

    /// Dispatch inside the app's foreground loop. A numberless keyboard event
    /// goes to the current key window; a closed addressed window stays closed.
    public func sendEvent(_ event: NSEvent) {
        let previous = event.window
        let target: NSWindow?
        switch event.type {
        case .keyDown, .keyUp, .flagsChanged:
            target = previous ?? (event.windowNumber == 0 ? keyWindow : nil)
        default:
            target = previous
        }
        guard let target, target.isVisible,
              event.windowNumber == 0 || event.windowNumber == target.windowNumber,
              window(withWindowNumber: target.windowNumber) === target else { return }
        event.window = target
        defer { event.window = previous }
        _ = target.dispatchEvent(event)
    }

    public func postEvent(_ event: NSEvent, atStart: Bool) {
        if atStart { postedEvents.insert(event, at: 0) } else { postedEvents.append(event) }
        schedulePostedEvent()
    }

    private func schedulePostedEvent() {
        guard !postedEventPending, !postedEvents.isEmpty else { return }
        postedEventPending = true
        DispatchQueue.main.async { [self] in
            sendEvent(postedEvents.removeFirst())
            postedEventPending = false
            schedulePostedEvent()
        }
    }

    public func finishLaunching() {
        guard !launched else { return }
        launched = true
        let willFinish = Notification(name: Self.willFinishLaunchingNotification, object: self)
        delegate?.applicationWillFinishLaunching(willFinish)
        NotificationCenter.default.post(willFinish)
        let didFinish = Notification(name: Self.didFinishLaunchingNotification, object: self)
        delegate?.applicationDidFinishLaunching(didFinish)
        NotificationCenter.default.post(didFinish)
    }

    public func run() {
        guard !running, termination != .accepted else { return }
        running = true
        craSetLastWindowClosedCallback {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                if app.delegate?.applicationShouldTerminateAfterLastWindowClosed(app) == true {
                    app.terminate(nil)
                }
            }
        }
        defer {
            craSetLastWindowClosedCallback(nil)
            running = false
        }
        finishLaunching()
        _ = PlatformWindow.run()
    }

    public func terminate(_ sender: Any?) {
        guard termination == .idle else { return }
        termination = .asking
        switch delegate?.applicationShouldTerminate(self) ?? .terminateNow {
        case .terminateCancel: termination = .idle
        case .terminateLater: termination = .waiting
        case .terminateNow: acceptTermination()
        }
    }

    public func reply(toApplicationShouldTerminate shouldTerminate: Bool) {
        guard termination == .waiting else { return }
        if shouldTerminate {
            acceptTermination()
        } else {
            termination = .idle
        }
    }

    /// Uses Chromium's browser close sequence after the application's own
    /// confirmation and save steps. The engine reports its final result later.
    public func useHostedBrowserTermination(_ request: @escaping @MainActor () -> Bool) -> Bool {
        guard termination == .idle, hostedBrowserQuit == nil else { return false }
        hostedBrowserQuit = request
        return true
    }

    @discardableResult
    public func cancelHostedBrowserTermination() -> Bool {
        guard termination == .waitingForBrowser else { return false }
        termination = .idle
        return true
    }

    public func completeHostedBrowserTermination() {
        guard termination == .waitingForBrowser else { return }
        finishTermination()
    }

    private func acceptTermination() {
        guard let hostedBrowserQuit else {
            finishTermination()
            return
        }
        termination = .waitingForBrowser
        if !hostedBrowserQuit() { _ = cancelHostedBrowserTermination() }
    }

    private func finishTermination() {
        termination = .accepted
        let notification = Notification(name: Self.willTerminateNotification, object: self)
        delegate?.applicationWillTerminate(notification)
        NotificationCenter.default.post(notification)
        #if os(Windows)
        WorkspaceActivation.shared.stop()
        craStopObservingSessionLock()
        #endif
        if running { craQuitEventLoop() }
    }
}
