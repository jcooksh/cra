import Foundation
import WinHost

@MainActor
public protocol NSApplicationDelegate: AnyObject {
    func applicationWillFinishLaunching(_ notification: Notification)
    func applicationDidFinishLaunching(_ notification: Notification)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
    func applicationWillTerminate(_ notification: Notification)
}

public extension NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {}
    func applicationDidFinishLaunching(_ notification: Notification) {}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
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

    private enum Termination {
        case idle, asking, waiting, accepted
    }

    private var termination = Termination.idle
    private var launched = false
    private var running = false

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

    private func acceptTermination() {
        termination = .accepted
        let notification = Notification(name: Self.willTerminateNotification, object: self)
        delegate?.applicationWillTerminate(notification)
        NotificationCenter.default.post(notification)
        if running { craQuitEventLoop() }
    }
}
