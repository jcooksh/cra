import Foundation

@MainActor
public protocol NSWindowDelegate: AnyObject {
    func windowShouldClose(_ sender: NSWindow) -> Bool
    func windowWillClose(_ notification: Notification)
    func windowDidBecomeMain(_ notification: Notification)
    func windowDidResignMain(_ notification: Notification)
    func windowDidBecomeKey(_ notification: Notification)
    func windowDidResignKey(_ notification: Notification)
}

public extension NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool { true }
    func windowWillClose(_ notification: Notification) {}
    func windowDidBecomeMain(_ notification: Notification) {}
    func windowDidResignMain(_ notification: Notification) {}
    func windowDidBecomeKey(_ notification: Notification) {}
    func windowDidResignKey(_ notification: Notification) {}
}
