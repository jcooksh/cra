import AppKit
import Foundation

@MainActor
private final class GeometryRecorder: NSView {
    var calls: [String] = []
    var notes: [Notification.Name] = []

    override var frame: NSRect {
        get { super.frame }
        set { calls.append("frame"); super.frame = newValue }
    }

    override func setFrameOrigin(_ origin: NSPoint) {
        calls.append("frame origin")
        super.setFrameOrigin(origin)
    }

    override func setFrameSize(_ size: NSSize) {
        calls.append("frame size")
        super.setFrameSize(size)
    }

    override var bounds: NSRect {
        get { super.bounds }
        set { calls.append("bounds"); super.bounds = newValue }
    }

    override func setBoundsOrigin(_ origin: NSPoint) {
        calls.append("bounds origin")
        super.setBoundsOrigin(origin)
    }

    override func setBoundsSize(_ size: NSSize) {
        calls.append("bounds size")
        super.setBoundsSize(size)
    }
}

@MainActor
func checkViewGeometry() -> [(Bool, String)] {
    let view = GeometryRecorder(frame: NSRect(x: 0, y: 0, width: 80, height: 40))
    view.postsBoundsChangedNotifications = true
    view.postsFrameChangedNotifications = true
    let frameNote = NSView.frameDidChangeNotification
    let boundsNote = NSView.boundsDidChangeNotification
    let observers = [frameNote, boundsNote].map { name in
        NotificationCenter.default.addObserver(forName: name, object: view, queue: nil) { note in
            MainActor.assumeIsolated { view.notes.append(note.name) }
        }
    }
    defer { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func dispatched(_ calls: [String], _ notes: [Notification.Name], _ body: () -> Void) -> Bool {
        view.calls.removeAll()
        view.notes.removeAll()
        body()
        return view.calls == calls && view.notes == notes
    }

    let frame = NSRect(x: 6, y: 8, width: 94, height: 71)
    let frameCalls = ["frame", "frame origin", "frame size"]
    let frameSet = dispatched(frameCalls, [frameNote]) { view.frame = frame }
        && view.frame == frame && view.bounds == NSRect(origin: .zero, size: frame.size)
    let unchanged = dispatched(frameCalls, []) { view.frame = frame }
    let move = dispatched(["frame origin"], [frameNote]) { view.setFrameOrigin(NSPoint(x: 11, y: 12)) }
    let resize = dispatched(["frame size"], [frameNote]) { view.setFrameSize(NSSize(width: 70, height: 41)) }

    let bounds = NSRect(x: 4, y: 7, width: 63, height: 37)
    let boundsSet = dispatched(["bounds", "bounds size", "bounds origin"], [boundsNote]) { view.bounds = bounds }
        && view.bounds == bounds
    let scale = dispatched(["bounds size"], [boundsNote]) { view.setBoundsSize(NSSize(width: 60, height: 30)) }
        && abs(view.bounds.origin.x - 4 * 60.0 / 63) < 0.00001
        && abs(view.bounds.origin.y - 7 * 30.0 / 37) < 0.00001
    let pan = dispatched(["bounds origin"], [boundsNote]) { view.setBoundsOrigin(NSPoint(x: 9, y: 9)) }

    // The child extends beyond its offset parent but remains inside the root.
    // hitTest takes a point in the receiver's superview coordinates.
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
    let parent = NSView(frame: NSRect(x: 20, y: 10, width: 30, height: 30))
    let child = NSView(frame: NSRect(x: 35, y: 5, width: 20, height: 20))
    root.addSubview(parent)
    parent.addSubview(child)
    let childPoint = NSPoint(x: 60, y: 20)
    let unclippedChild = root.hitTest(childPoint) === child
    parent.clipsToBounds = true
    let clippedChild = root.hitTest(childPoint) === root
    parent.clipsToBounds = false
    let outsideChildren = root.hitTest(NSPoint(x: 115, y: 75)) === root
    return [
        (frameSet, "setting a frame dispatches origin then size and sends one frame notification"),
        (unchanged, "unchanged frames reach subclass layout overrides without notifying observers"),
        (move && resize, "direct frame component setters reach their respective subclass overrides once"),
        (boundsSet, "setting bounds dispatches size then origin and sends one bounds notification"),
        (scale && pan, "direct bounds setters preserve scaling and dispatch order"),
        (unclippedChild, "hit testing reaches an offset child outside its unclipped parent"),
        (clippedChild, "hit testing rejects an offset child outside its clipped parent"),
        (outsideChildren, "hit testing falls back to the containing view outside its children"),
    ]
}
