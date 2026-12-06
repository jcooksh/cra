import Foundation
import WinHost
import WinSDK

public extension NSApplication {
    nonisolated static let willBecomeActiveNotification = Notification.Name("NSApplicationWillBecomeActiveNotification")
    nonisolated static let didBecomeActiveNotification = Notification.Name("NSApplicationDidBecomeActiveNotification")
    nonisolated static let willResignActiveNotification = Notification.Name("NSApplicationWillResignActiveNotification")
    nonisolated static let didResignActiveNotification = Notification.Name("NSApplicationDidResignActiveNotification")

    var windows: [NSWindow] {
        let native = nativeWindows(visibleOnly: false)
        let hosted = Set(native.map(ObjectIdentifier.init))
        return native + knownWindows.compactMap(\.window).filter { !hosted.contains(ObjectIdentifier($0)) }
    }
    var orderedWindows: [NSWindow] { nativeWindows(visibleOnly: true) }

    var isFullKeyboardAccessEnabled: Bool { true }
    func accessibilityWindows() -> [Any]? { windows }

    var isActive: Bool { keyWindow != nil }

    func window(withWindowNumber number: Int) -> NSWindow? {
        UnsafeMutableRawPointer(bitPattern: number).flatMap { hostedWindows[$0] }
    }

    var keyWindow: NSWindow? {
        guard let handle = craForegroundApplicationWindow() else { return nil }
        return hostedWindows[handle]
    }

    var mainWindow: NSWindow? {
        if let lastMainWindow, lastMainWindow.isVisible, !lastMainWindow.isMiniaturized { return lastMainWindow }
        if let keyWindow, keyWindow.isVisible, keyWindow.canBecomeMain, !keyWindow.isMiniaturized { return keyWindow }
        return orderedWindows.first { $0.isVisible && $0.canBecomeMain && !$0.isMiniaturized }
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
        if allowsHostedActivation?(NSRunningApplication.current.isActive) == false { return }
        if isActive { return }
        // Windows enforces its foreground policy even when the caller requests activation explicitly.
        let target = mainWindow ?? orderedWindows.first ?? windows.first
        if let handle = target?.nativeWindowHandle { _ = craActivateApplicationWindow(handle) }
        checkActivationSoon()
    }

    @discardableResult
    func requestUserAttention(_ requestType: RequestUserAttentionType) -> Int {
        if let handle = (mainWindow ?? orderedWindows.first ?? windows.first)?.nativeWindowHandle {
            var info = FLASHWINFO()
            info.cbSize = UINT(MemoryLayout<FLASHWINFO>.size)
            info.hwnd = handle.assumingMemoryBound(to: HWND__.self)
            info.dwFlags = DWORD(FLASHW_ALL | FLASHW_TIMERNOFG)
            info.uCount = requestType == .criticalRequest ? 5 : 1
            info.dwTimeout = 0
            _ = FlashWindowEx(&info)
        }
        return 0
    }

    func cancelUserAttentionRequest(_ request: Int) {}
}

extension NSApplication {
    func hostedWindowSetChanged() {
        if hostedWindows.isEmpty {
            craSetWindowOcclusionInvalidation(nil)
        } else {
            craSetWindowOcclusionInvalidation {
                MainActor.assumeIsolated { NSApplication.shared.checkWindowOcclusionSoon() }
            }
            checkWindowOcclusionSoon()
        }
    }

    func checkWindowOcclusionSoon() {
        guard !hostedWindows.isEmpty, !occlusionCheckPending else { return }
        occlusionCheckPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) {
            self.occlusionCheckPending = false
            var snapshot: [(UnsafeMutableRawPointer, Bool)] = []
            let valid = withUnsafeMutablePointer(to: &snapshot) { result in
                craVisitWindowOcclusion({ context, handle, visible in
                    guard let context, let handle else { return }
                    let output = context.assumingMemoryBound(to: [(UnsafeMutableRawPointer, Bool)].self)
                    output.pointee.append((handle, visible != 0))
                }, UnsafeMutableRawPointer(result))
            }
            guard valid != 0 else { return }
            for (handle, visible) in snapshot {
                self.hostedWindows[handle]?.updateOcclusionState(visible: visible)
            }
        }
    }

    func rememberWindow(_ window: NSWindow) {
        knownWindows.removeAll { $0.window == nil }
        if !knownWindows.contains(where: { $0.window === window }) {
            knownWindows.append(WindowReference(window: window))
        }
    }

    func forgetWindow(_ window: NSWindow) {
        knownWindows.removeAll { $0.window == nil || $0.window === window }
    }

    func setMainWindow(_ next: NSWindow?) {
        let previous = lastMainWindow
        guard previous !== next else { return }
        lastMainWindow = next
        if let previous {
            let note = Notification(name: NSWindow.didResignMainNotification, object: previous)
            previous.delegate?.windowDidResignMain(note)
            NotificationCenter.default.post(note)
        }
        if let next, lastMainWindow === next {
            let note = Notification(name: NSWindow.didBecomeMainNotification, object: next)
            next.delegate?.windowDidBecomeMain(note)
            NotificationCenter.default.post(note)
        }
    }

    func checkActivationSoon() {
        guard !activationCheckPending else { return }
        activationCheckPending = true
        DispatchQueue.main.async {
            self.activationCheckPending = false
            let active = self.isActive
            self.setMainWindow(self.mainWindow)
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
