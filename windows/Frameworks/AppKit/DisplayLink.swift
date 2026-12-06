#if os(Windows)
import Foundation
import WinHost

public func CACurrentMediaTime() -> TimeInterval { craDisplayMonotonicTime() }

public final class NSWorkspace {
    public static let shared = NSWorkspace()
    let notifications = NotificationCenter()

    public var notificationCenter: NotificationCenter {
        if Thread.isMainThread { MainActor.assumeIsolated { WorkspaceActivation.shared.start() } }
        return notifications
    }

    private init() {}

    public var accessibilityDisplayShouldReduceMotion: Bool { craDisplayReduceMotion() != 0 }
    public var accessibilityDisplayShouldIncreaseContrast: Bool { false }
}

/// A selector translated from a Swift instance method receiving one display link.
public struct DisplayLinkSelector {
    private let action: @MainActor (AnyObject, CADisplayLink) -> Bool

    public init<Target: AnyObject>(_ target: Target.Type, invoke: @escaping @MainActor (Target, CADisplayLink) -> Void) {
        action = { object, link in
            guard let receiver = object as? Target else { return false }
            invoke(receiver, link)
            return true
        }
    }

    @MainActor fileprivate func call(_ target: AnyObject, link: CADisplayLink) -> Bool { action(target, link) }
}

@MainActor public final class CADisplayLink {
    private class CallbackOwner {
        weak var link: CADisplayLink?
        var timer: OpaquePointer?

        init(_ link: CADisplayLink) { self.link = link }
    }

    private weak var view: NSView?
    private weak var window: NSWindow?
    private weak var target: AnyObject?
    private let selector: DisplayLinkSelector
    private weak var registration: CallbackOwner?
    private var invalidated = false
    public private(set) var timestamp: TimeInterval = 0
    public private(set) var targetTimestamp: TimeInterval = 0

    private var attachedWindow: NSWindow? { window ?? view?.window }

    fileprivate init(view: NSView, target: AnyObject, selector: DisplayLinkSelector) {
        self.view = view
        self.target = target
        self.selector = selector
    }

    fileprivate init(window: NSWindow, target: AnyObject, selector: DisplayLinkSelector) {
        self.window = window
        self.target = target
        self.selector = selector
    }

    public func add(to runLoop: RunLoop, forMode mode: RunLoop.Mode) {
        guard !invalidated, registration == nil, runLoop === RunLoop.main, mode == .common || mode == .default,
              let handle = attachedWindow?.displayHandle else { return }
        let owner = CallbackOwner(self)
        let context = Unmanaged.passRetained(owner)
        guard let native = craDisplayLinkStart(handle, { context, now, target in
            guard let context else { return }
            let owner = Unmanaged<CallbackOwner>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if let link = owner.link {
                    link.tick(now: now, target: target)
                } else if let timer = owner.timer {
                    craDisplayLinkStop(timer)
                }
            }
        }, { context in
            guard let context else { return }
            let owner = Unmanaged<CallbackOwner>.fromOpaque(context).takeRetainedValue()
            owner.timer = nil
        }, context.toOpaque()) else {
            context.release()
            return
        }
        timestamp = CACurrentMediaTime()
        targetTimestamp = timestamp
        owner.timer = native
        registration = owner
    }

    public func invalidate() {
        invalidated = true
        if let timer = registration?.timer { craDisplayLinkStop(timer) }
        registration = nil
    }

    private func tick(now: TimeInterval, target next: TimeInterval) {
        guard !invalidated, let window = attachedWindow, window.displayHandle != nil,
              let target else {
            invalidate()
            return
        }
        timestamp = now
        targetTimestamp = next
        if !selector.call(target, link: self) { invalidate() }
    }
}

public extension NSView {
    @MainActor func displayLink(target: AnyObject, selector: DisplayLinkSelector) -> CADisplayLink {
        CADisplayLink(view: self, target: target, selector: selector)
    }
}

public extension NSWindow {
    func displayLink(target: AnyObject, selector: DisplayLinkSelector) -> CADisplayLink {
        CADisplayLink(window: self, target: target, selector: selector)
    }
}
#endif
