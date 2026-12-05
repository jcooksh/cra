import Foundation
import WinHost
import WinSDK

public extension NSApplication {
    nonisolated static let willBecomeActiveNotification = Notification.Name("NSApplicationWillBecomeActiveNotification")
    nonisolated static let didBecomeActiveNotification = Notification.Name("NSApplicationDidBecomeActiveNotification")
    nonisolated static let willResignActiveNotification = Notification.Name("NSApplicationWillResignActiveNotification")
    nonisolated static let didResignActiveNotification = Notification.Name("NSApplicationDidResignActiveNotification")

    var windows: [NSWindow] { nativeWindows(visibleOnly: false) }
    var orderedWindows: [NSWindow] { nativeWindows(visibleOnly: true) }

    var isActive: Bool { keyWindow != nil }

    func window(withWindowNumber number: Int) -> NSWindow? {
        UnsafeMutableRawPointer(bitPattern: number).flatMap { hostedWindows[$0] }
    }

    var keyWindow: NSWindow? {
        guard let handle = craForegroundApplicationWindow() else { return nil }
        return hostedWindows[handle]
    }

    var mainWindow: NSWindow? {
        if let keyWindow, keyWindow.canBecomeMain { return keyWindow }
        if let lastMainWindow, lastMainWindow.isVisible { return lastMainWindow }
        return orderedWindows.first { $0.canBecomeMain }
    }

    func activationPolicy() -> ActivationPolicy { currentPolicy }

    @discardableResult
    func setActivationPolicy(_ policy: ActivationPolicy) -> Bool {
        currentPolicy = policy
        var success = true
        for window in windows {
            if window.platformHost?.setAccessory(policy == .accessory) == false { success = false }
        }
        return success
    }

    func hide(_ sender: Any?) {
        guard !isHidden else { return }
        keyBeforeHiding = keyWindow
        isHidden = true
        for window in windows { window.platformHost?.setApplicationHidden(true) }
        checkActivationSoon()
    }

    func unhide(_ sender: Any?) {
        guard isHidden else { return }
        isHidden = false
        for window in windows.reversed() { window.platformHost?.setApplicationHidden(false) }
        if let keyBeforeHiding, keyBeforeHiding.isVisible, !keyBeforeHiding.isMiniaturized {
            keyBeforeHiding.makeKey()
        }
        keyBeforeHiding = nil
        checkActivationSoon()
    }

    func deactivate() {
        guard isActive else { return }
        _ = SetActiveWindow(nil)
        checkActivationSoon()
    }

    func activate(ignoringOtherApps: Bool = false) {
        if isActive { return }
        // Windows enforces its foreground policy even when the caller requests activation explicitly.
        let target = mainWindow ?? orderedWindows.first ?? windows.first
        if let handle = target?.nativeWindowHandle { _ = craActivateApplicationWindow(handle) }
        checkActivationSoon()
    }
}

extension NSApplication {
    func checkActivationSoon() {
        guard !activationCheckPending else { return }
        activationCheckPending = true
        DispatchQueue.main.async {
            self.activationCheckPending = false
            let active = self.isActive
            if let key = self.keyWindow, key.canBecomeMain { self.lastMainWindow = key }
            guard self.lastReportedActivation != active else { return }
            self.lastReportedActivation = active
            for window in self.windows { window.platformHost?.updateWindowActivation(active) }
            self.sendActivationNotifications(active: active)
        }
    }

    private func sendActivationNotifications(active: Bool) {
        let will = Notification(name: active ? Self.willBecomeActiveNotification : Self.willResignActiveNotification, object: self)
        let did = Notification(name: active ? Self.didBecomeActiveNotification : Self.didResignActiveNotification, object: self)
        if active { delegate?.applicationWillBecomeActive(will) }
        else { delegate?.applicationWillResignActive(will) }
        NotificationCenter.default.post(will)
        if active { delegate?.applicationDidBecomeActive(did) }
        else { delegate?.applicationDidResignActive(did) }
        NotificationCenter.default.post(did)
    }

    private func nativeWindows(visibleOnly: Bool) -> [NSWindow] {
        var snapshot: [(UnsafeMutableRawPointer, Bool)] = []
        withUnsafeMutablePointer(to: &snapshot) { result in
            craVisitApplicationWindows({ context, hwnd, visible in
                guard let context, let hwnd else { return }
                let output = context.assumingMemoryBound(to: [(UnsafeMutableRawPointer, Bool)].self)
                output.pointee.append((hwnd, visible != 0))
            }, UnsafeMutableRawPointer(result))
        }
        return snapshot.compactMap { hwnd, visible in
            visibleOnly && !visible ? nil : hostedWindows[hwnd]
        }
    }
}
