import Foundation
import WinHost

public extension NSEvent {
    /// Runs the original local monitors over a native Chromium viewport event.
    /// Chromium owns normal dispatch after this returns.
    @MainActor
    static func filterHostedMouseEvent(_ event: NSEvent) -> NSEvent? { filterLocal(event) }

    @MainActor
    static func enterExitEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags,
                               timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                               eventNumber: Int, trackingNumber: Int, userData: UnsafeMutableRawPointer?) -> NSEvent? {
        guard type == .mouseEntered || type == .mouseExited || type == .cursorUpdate else { return nil }
        let window = NSApplication.shared.window(withWindowNumber: windowNumber)
        guard windowNumber == 0 || window != nil else { return nil }
        return NSEvent(type: type, window: window, at: location, clickCount: 0, modifiers: modifierFlags,
                       timestamp: timestamp, eventNumber: eventNumber, trackingNumber: trackingNumber, userData: userData)
    }

    @MainActor
    static func mouseEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags,
                           timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                           eventNumber: Int, clickCount: Int, pressure: Float, buttonNumber: Int? = nil) -> NSEvent? {
        switch type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp,
             .otherMouseDown, .otherMouseDragged, .otherMouseUp, .mouseMoved:
            break
        default:
            return nil
        }
        if let buttonNumber {
            let inferred = type.inferredButton
            guard inferred == 2 ? (2...4).contains(buttonNumber) : inferred == buttonNumber else { return nil }
        }
        let window = NSApplication.shared.window(withWindowNumber: windowNumber)
        guard windowNumber == 0 || window != nil else { return nil }
        return NSEvent(type: type, window: window, at: location, clickCount: clickCount,
                       modifiers: modifierFlags, timestamp: timestamp, eventNumber: eventNumber, pressure: pressure,
                       buttonNumber: buttonNumber)
    }
}

public extension NSWindow {
    var windowNumber: Int { nativeWindowHandle.map { Int(bitPattern: $0) } ?? 0 }

    @MainActor
    static func windowNumber(at point: NSPoint, belowWindowWithWindowNumber reference: Int) -> Int {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return 0 }
        let native = screen.nativePoint(fromLogical: point)
        guard let x = Int32(exactly: native.x.rounded()), let y = Int32(exactly: native.y.rounded()) else { return 0 }
        let below = UnsafeMutableRawPointer(bitPattern: reference)
        return craWindowAtPoint(x, y, below).map { Int(bitPattern: $0) } ?? 0
    }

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
