import Foundation
import WinHost

public extension NSWindow {
    static let willEnterFullScreenNotification = Notification.Name("NSWindowWillEnterFullScreenNotification")
    static let didEnterFullScreenNotification = Notification.Name("NSWindowDidEnterFullScreenNotification")
    static let willExitFullScreenNotification = Notification.Name("NSWindowWillExitFullScreenNotification")
    static let didExitFullScreenNotification = Notification.Name("NSWindowDidExitFullScreenNotification")

    var isFullscreenForMenu: Bool {
        styleMask.contains(.fullScreen) || nativeWindowHandle.map { craWindowHasHostedFullscreen($0) != 0 } == true
    }

    /// The renderer has released its own native placement. An independent
    /// window fullscreen request, if any, can now restore the window.
    @MainActor func hostedContentFullscreenDidEnd() {
        guard let handle = nativeWindowHandle, craWindowHasHostedFullscreen(handle) == 0 else { return }
        craWindowRefreshFullscreenTaskbar(handle)
        let exitWindow = hostedFullscreenExitRequest == true
        hostedFullscreenExitRequest = nil
        if exitWindow, styleMask.contains(.fullScreen) { changeFullscreen(entering: false, handle: handle) }
    }
}

extension NSWindow: NSMenuItemValidation {
    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == Selector("toggleFullScreen:") else { return true }
        item.title = isFullscreenForMenu ? "Exit Full Screen" : "Enter Full Screen"
        return canToggleFullScreen
    }
}

extension NSWindow {
    var canToggleFullScreen: Bool {
        guard !fullscreenTransition, hostedFullscreenExitRequest == nil, !isSheet,
              let handle = nativeWindowHandle else { return false }
        return craWindowCanFullscreen(handle) != 0
    }

    @MainActor func performFullscreenToggle() {
        guard canToggleFullScreen, let handle = nativeWindowHandle else { return }
        if craWindowHasHostedFullscreen(handle) != 0 {
            hostedFullscreenExitRequest = styleMask.contains(.fullScreen)
            if delegate?.windowExitHostedContentFullscreen(self) != true {
                hostedFullscreenExitRequest = nil
            } else {
                hostedContentFullscreenDidEnd()
            }
            return
        }

        changeFullscreen(entering: !styleMask.contains(.fullScreen), handle: handle)
    }

    @MainActor private func changeFullscreen(entering: Bool, handle: UnsafeMutableRawPointer) {
        guard !fullscreenTransition else { return }
        fullscreenTransition = true
        frameAnimation = nil
        defer { fullscreenTransition = false }

        let willName = entering ? NSWindow.willEnterFullScreenNotification : NSWindow.willExitFullScreenNotification
        let will = Notification(name: willName, object: self)
        if entering { delegate?.windowWillEnterFullScreen(will) }
        else { delegate?.windowWillExitFullScreen(will) }
        NotificationCenter.default.post(will)

        guard nativeWindowHandle == handle else { return }
        guard craWindowSetFullscreen(handle, entering ? 1 : 0) != 0 else {
            if entering { delegate?.windowDidFailToEnterFullScreen(self) }
            else { delegate?.windowDidFailToExitFullScreen(self) }
            return
        }
        guard nativeWindowHandle == handle else { return }
        if entering { styleMask.insert(.fullScreen) }
        else { styleMask.remove(.fullScreen) }

        let didName = entering ? NSWindow.didEnterFullScreenNotification : NSWindow.didExitFullScreenNotification
        let did = Notification(name: didName, object: self)
        if entering { delegate?.windowDidEnterFullScreen(did) }
        else { delegate?.windowDidExitFullScreen(did) }
        NotificationCenter.default.post(did)
    }
}
