import Foundation

@preconcurrency @MainActor
public protocol NSWindowDelegate: AnyObject {
    func windowShouldClose(_ sender: NSWindow) -> Bool
    func windowWillClose(_ notification: Notification)
    func windowDidMove(_ notification: Notification)
    func windowDidResize(_ notification: Notification)
    func windowDidBecomeMain(_ notification: Notification)
    func windowDidResignMain(_ notification: Notification)
    func windowDidBecomeKey(_ notification: Notification)
    func windowDidResignKey(_ notification: Notification)
    func windowDidChangeOcclusionState(_ notification: Notification)
    func windowWillEnterFullScreen(_ notification: Notification)
    func windowDidEnterFullScreen(_ notification: Notification)
    func windowWillExitFullScreen(_ notification: Notification)
    func windowDidExitFullScreen(_ notification: Notification)
    func windowDidFailToEnterFullScreen(_ window: NSWindow)
    func windowDidFailToExitFullScreen(_ window: NSWindow)
    func windowExitHostedContentFullscreen(_ window: NSWindow) -> Bool
}

public extension NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool { true }
    func windowWillClose(_ notification: Notification) {}
    func windowDidMove(_ notification: Notification) {}
    func windowDidResize(_ notification: Notification) {}
    func windowDidBecomeMain(_ notification: Notification) {}
    func windowDidResignMain(_ notification: Notification) {}
    func windowDidBecomeKey(_ notification: Notification) {}
    func windowDidResignKey(_ notification: Notification) {}
    func windowDidChangeOcclusionState(_ notification: Notification) {}
    func windowWillEnterFullScreen(_ notification: Notification) {}
    func windowDidEnterFullScreen(_ notification: Notification) {}
    func windowWillExitFullScreen(_ notification: Notification) {}
    func windowDidExitFullScreen(_ notification: Notification) {}
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {}
    func windowDidFailToExitFullScreen(_ window: NSWindow) {}
    func windowExitHostedContentFullscreen(_ window: NSWindow) -> Bool { false }
}
