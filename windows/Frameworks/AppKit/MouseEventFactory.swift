import Foundation
import WinHost

public extension NSEvent {
    /// Runs the original local monitors over a native Chromium viewport event.
    /// Chromium owns normal dispatch after this returns.
    @MainActor
    static func filterHostedMouseEvent(_ event: NSEvent) -> NSEvent? { filterLocal(event) }

    @MainActor
    static func mouseEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags,
                           timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                           eventNumber: Int, clickCount: Int, pressure: Float) -> NSEvent? {
        switch type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved:
            break
        default:
            return nil
        }
        let window = UnsafeMutableRawPointer(bitPattern: windowNumber).flatMap { NSApplication.shared.hostedWindows[$0] }
        guard windowNumber == 0 || window != nil else { return nil }
        return NSEvent(type: type, window: window, at: location, clickCount: clickCount,
                       modifiers: modifierFlags, timestamp: timestamp, eventNumber: eventNumber, pressure: pressure)
    }
}

public extension NSWindow {
    var windowNumber: Int { nativeWindowHandle.map { Int(bitPattern: $0) } ?? 0 }

    func platformResizeHit(at point: NSPoint) -> Bool? {
        guard let nativeWindowHandle else { return nil }
        let hit = craWindowResizeHit(nativeWindowHandle, point.x, point.y)
        return hit < 0 ? nil : hit != 0
    }
}

public extension NSCursor {
    static var platformShowsArrow: Bool? {
        let result = craSystemShowsArrowCursor()
        return result < 0 ? nil : result != 0
    }
}
