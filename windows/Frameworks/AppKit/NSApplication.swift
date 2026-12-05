import Foundation
import WinHost

@MainActor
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

@MainActor
public var NSApp: NSApplication! { NSApplication.shared }

@MainActor
public final class NSApplication: NSObject {
    public enum TerminateReply: UInt {
        case terminateCancel = 0
        case terminateNow = 1
        case terminateLater = 2
    }

    public nonisolated static let willFinishLaunchingNotification = Notification.Name("NSApplicationWillFinishLaunchingNotification")
    public nonisolated static let didFinishLaunchingNotification = Notification.Name("NSApplicationDidFinishLaunchingNotification")
    public nonisolated static let willTerminateNotification = Notification.Name("NSApplicationWillTerminateNotification")
    public static let shared = NSApplication()
    public weak var delegate: (any NSApplicationDelegate)?

    #if os(Windows)
    public nonisolated static let appearanceDidChangeNotification = Notification.Name("NSApplicationAppearanceDidChange")

    public var appearance: NSAppearance? {
        didSet {
            if appearance != oldValue { notifyAppearanceChange() }
        }
    }
    public private(set) var systemAppearance = NSAppearance.light
    public var effectiveAppearance: NSAppearance { appearance ?? systemAppearance }
    private var appearanceRefreshQueued = false

    public func refreshSystemAppearance() {
        let dark = craReadSystemDarkAppearance()
        guard dark >= 0 else { return }
        let next = dark == 0 ? NSAppearance.light : NSAppearance.dark
        guard next != systemAppearance else { return }
        systemAppearance = next
        notifyAppearanceChange()
    }

    func scheduleSystemAppearanceRefresh() {
        guard !appearanceRefreshQueued else { return }
        appearanceRefreshQueued = true
        DispatchQueue.main.async { [self] in
            appearanceRefreshQueued = false
            refreshSystemAppearance()
        }
    }

    private func notifyAppearanceChange() {
        NotificationCenter.default.post(name: Self.appearanceDidChangeNotification, object: self)
    }

    /// Sets the icon on existing and future HWNDs owned by the application thread.
    public var applicationIconImage: NSImage? {
        get { selectedIcon }
        set {
            if let image = newValue {
                guard let large = Self.makeIcon(image, small: false) else { return }
                guard let small = Self.makeIcon(image, small: true) else {
                    craDestroyWindowIcon(large)
                    return
                }
                craSetApplicationIcons(large, small)
            } else {
                craSetApplicationIcons(nil, nil)
            }
            selectedIcon = newValue
        }
    }

    private var selectedIcon: NSImage?

    private static func makeIcon(_ image: NSImage, small: Bool) -> UnsafeMutableRawPointer? {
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
    weak var lastMainWindow: NSWindow?
    var lastReportedActivation = false
    var activationCheckPending = false

    public var mainMenu: NSMenu? {
        didSet {
            for window in windows { window.platformHost?.setApplicationMenu(mainMenu) }
        }
    }
    public var windowsMenu: NSMenu?
    public var helpMenu: NSMenu?


    private override init() { super.init() }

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
        if running { craQuitEventLoop() }
    }
}
