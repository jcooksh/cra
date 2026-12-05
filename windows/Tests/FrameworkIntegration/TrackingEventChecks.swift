import AppKit
import Foundation

@MainActor
private final class TrackingEventRecorder: NSResponder {
    var events: [NSEvent] = []
    override func mouseEntered(with event: NSEvent) { events.append(event) }
    override func mouseMoved(with event: NSEvent) { events.append(event) }
    override func mouseExited(with event: NSEvent) { events.append(event) }
}

@MainActor
func checkTrackingEvents() -> [(Bool, String)] {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 60))
    let window = NSWindow(contentRect: view.frame, styleMask: [], backing: .buffered, defer: true)
    window.contentView = view
    let owner = TrackingEventRecorder()
    let region = NSTrackingArea(rect: NSRect(x: 0, y: 0, width: 30, height: 30),
                                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                owner: owner, userInfo: nil)
    view.addTrackingArea(region)
    window.dispatchPointer(.mouseMoved, at: NSPoint(x: 10, y: 10))
    window.dispatchPointer(.mouseMoved, at: NSPoint(x: 14, y: 19), modifiers: [.shift], timestamp: 12.5)
    window.dispatchPointer(.mouseMoved, at: NSPoint(x: 45, y: 45))
    let sequence = owner.events.map(\.type) == [.mouseEntered, .mouseMoved, .mouseMoved, .mouseExited]
    let move = owner.events.dropFirst(2).first
    var marker: UInt8 = 1
    let factory = withUnsafeMutablePointer(to: &marker) { pointer in
        guard let event = NSEvent.enterExitEvent(with: .mouseExited, location: NSPoint(x: CGFloat.nan, y: CGFloat.nan),
                                                modifierFlags: [.option], timestamp: 2, windowNumber: 0, context: nil,
                                                eventNumber: 7, trackingNumber: 13, userData: pointer) else { return false }
        let responder: NSResponder = owner
        responder.mouseExited(with: event)
        return owner.events.last === event && event.trackingNumber == 13 && event.eventNumber == 7 &&
            event.timestamp == 2 && event.modifierFlags == [.option] && event.userData == UnsafeMutableRawPointer(pointer) &&
            event.trackingArea == nil && event.locationInWindow.x.isNaN
    }
    return [
        (sequence && owner.events.prefix(4).allSatisfy { $0.trackingArea === region },
         "tracking delivers enter, motion and exit to the actual area owner"),
        (move?.modifierFlags == [.shift] && move?.timestamp == 12.5 && move?.deltaX == 4 && move?.deltaY == 9,
         "tracked motion preserves native time, modifiers and delta"),
        (factory, "original tracking event factory preserves metadata and dispatches through NSResponder"),
    ]
}
