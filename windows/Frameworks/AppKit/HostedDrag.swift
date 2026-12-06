import Foundation

@_spi(WindowsHosting) public struct HostedDragAction {
    let minimumDistance: CGFloat
    let location: @MainActor (NSView, NSPoint) -> NSPoint
    let changed: @MainActor (NSPoint, NSPoint, TimeInterval) -> Void
    let ended: @MainActor (NSPoint, NSPoint, TimeInterval) -> Void

    public init(minimumDistance: CGFloat, location: @escaping @MainActor (NSView, NSPoint) -> NSPoint,
                changed: @escaping @MainActor (NSPoint, NSPoint, TimeInterval) -> Void,
                ended: @escaping @MainActor (NSPoint, NSPoint, TimeInterval) -> Void) {
        self.minimumDistance = minimumDistance.isFinite ? max(0, minimumDistance) : 10
        self.location = location
        self.changed = changed
        self.ended = ended
    }
}

@MainActor final class HostedDragSession {
    private weak var view: NSView?
    private let initial: HostedDragAction
    private let screenStart: NSPoint
    private let start: NSPoint
    private var last: (screen: NSPoint, location: NSPoint, timestamp: TimeInterval)?
    private(set) var hasRecognized = false

    init(view: NSView, action: HostedDragAction, event: NSEvent, window: NSWindow) {
        self.view = view
        initial = action
        screenStart = window.convertPoint(toScreen: event.locationInWindow)
        start = action.location(view, event.locationInWindow)
    }

    func isReady(for event: NSEvent, in window: NSWindow) -> Bool {
        guard view?.window === window, view?.hostedDrag != nil else { return false }
        if hasRecognized { return true }
        let next = window.convertPoint(toScreen: event.locationInWindow)
        return hypot(next.x - screenStart.x, next.y - screenStart.y) >= initial.minimumDistance
    }

    func update(_ event: NSEvent) {
        guard let view, let window = view.window, let action = view.hostedDrag else { return }
        let screen = window.convertPoint(toScreen: event.locationInWindow)
        if last?.screen == screen { return }
        let location = action.location(view, event.locationInWindow)
        hasRecognized = true
        last = (screen, location, event.timestamp)
        action.changed(start, location, event.timestamp)
    }

    func finish(at event: NSEvent? = nil) {
        if let event { update(event) }
        guard let last else { return }
        self.last = nil
        let action = view?.hostedDrag ?? initial
        let location: NSPoint
        if let event, let view { location = action.location(view, event.locationInWindow) }
        else { location = last.location }
        action.ended(start, location, event?.timestamp ?? last.timestamp)
    }
}
