import AppKit
import CWinRT
import Foundation
@_spi(WinRTInternal) import UWP
import WindowsFoundation
import WinSDK

extension NSWorkspace {
    public static let accessibilityDisplayOptionsDidChangeNotification =
        Notification.Name("NSWorkspaceAccessibilityDisplayOptionsDidChange")

    public var accessibilityDisplayShouldReduceTransparency: Bool {
        let display = WindowsDisplayAccessibility.shared
        display.startIfOnMainThread()
        return display.reduceTransparency
    }

    public var notificationCenter: NotificationCenter {
        let display = WindowsDisplayAccessibility.shared
        display.startIfOnMainThread()
        return display.notifications
    }
}

/// The Windows setting enables transparency, the inverse of Cra's preference.
/// UISettings and its event subscription live on the Windows UI thread.
final class WindowsDisplayAccessibility: @unchecked Sendable {
    static let shared = WindowsDisplayAccessibility()
    let notifications = NotificationCenter()

    private let lock = NSLock()
    private var reduced = true
    private var attempted = false
    private var settings: __ABI_Windows_UI_ViewManagement.IUISettings4?
    private var registration: CWinRT.EventRegistrationToken?

    var reduceTransparency: Bool { lock.withLock { reduced } }

    var isObserving: Bool {
        precondition(Thread.isMainThread)
        return registration != nil
    }

    private init() {}

    func startIfOnMainThread() {
        guard Thread.isMainThread, !attempted else { return }
        attempted = true

        // The shared observer lives for the lifetime of this UI apartment.
        let result = RoInitialize(RO_INIT_SINGLETHREADED)
        let apartmentAlreadyInitialized = HRESULT(bitPattern: 0x80010106) // RPC_E_CHANGED_MODE
        guard result >= 0 || result == apartmentAlreadyInitialized else {
            NSLog("Cra: could not initialize WinRT display settings (%d)", result)
            return
        }

        do {
            let factory: WindowsFoundation.IActivationFactory =
                try WindowsFoundation.RoGetActivationFactory("Windows.UI.ViewManagement.UISettings")
            let instance = try factory.ActivateInstance()
            let settings: __ABI_Windows_UI_ViewManagement.IUISettings4 = try instance.QueryInterface()
            self.settings = settings
            defer { refresh() }
            registration = try settings.add_AdvancedEffectsEnabledChanged { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        } catch {
            NSLog("Cra: could not observe WinRT display settings: %@", String(describing: error))
        }
    }

    private func refresh() {
        precondition(Thread.isMainThread)
        guard let settings, let effectsEnabled = try? settings.get_AdvancedEffectsEnabled() else { return }
        MainActor.assumeIsolated { NSVisualEffectView.systemAllowsDesktopBackdrop = effectsEnabled }
        let next = !effectsEnabled
        let changed = lock.withLock {
            guard reduced != next else { return false }
            reduced = next
            return true
        }
        if changed {
            notifications.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }
    }
}
