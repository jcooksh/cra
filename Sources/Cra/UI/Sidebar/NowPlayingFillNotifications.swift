import AppKit

/// Keeps the player fill in step with its window during fullscreen transitions.
@MainActor
final class NowPlayingFillNotifications: NSObject {
    private(set) var fullScreen = false
    private weak var window: NSWindow?
    private let refresh: () -> Void

    init(displayChange: Notification.Name, refresh: @escaping () -> Void) {
        self.refresh = refresh
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(reduceTransparencyChanged),
                                               name: displayChange, object: nil)
    }

    func bound(to window: NSWindow?) {
        let center = NotificationCenter.default
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.removeObserver(self, name: name, object: nil)
        }
        self.window = window
        if let window {
            center.addObserver(self, selector: #selector(willEnterFullScreen), name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(willExitFullScreen), name: NSWindow.willExitFullScreenNotification, object: window)
            // Settled notifications also handle a transition that the window gives up on.
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(fullScreenSettled), name: NSWindow.didExitFullScreenNotification, object: window)
        }
        fullScreen = window?.styleMask.contains(.fullScreen) ?? false
    }

    @objc private func willEnterFullScreen() { fullScreen = true; refresh() }
    @objc private func willExitFullScreen() { fullScreen = false; refresh() }
    @objc private func fullScreenSettled() { fullScreen = window?.styleMask.contains(.fullScreen) ?? false; refresh() }
    @objc private func reduceTransparencyChanged() { refresh() }
}
