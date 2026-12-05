import AppKit
import CraCore
import Foundation
import WinSDK

@MainActor
private final class WindowFullscreenChecks: NSApplicationDelegate, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 680, height: 440),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    private let viewMenu = NSMenu(title: "View")
    private let item = NSMenuItem(title: "Enter Full Screen", action: Selector("toggleFullScreen:"), keyEquivalent: "\u{f70e}")
    private var layout = WindowFullscreenLayout()
    private var callbacks: [String] = []
    private var observation: [NSObjectProtocol] = []
    private var notifications: [Notification.Name] = []
    private var lines: [String] = []
    private var hideDuringWillEnter = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.keyEquivalentModifierMask = []
        viewMenu.addItem(item)
        let menus = NSMenu()
        let view = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        view.submenu = viewMenu
        menus.addItem(view)
        NSApplication.shared.mainMenu = menus

        window.delegate = self
        window.title = "Cra native window fullscreen"
        window.makeKeyAndOrderFront(nil)
        for event in [NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                      NSWindow.willExitFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observation.append(NotificationCenter.default.addObserver(forName: event, object: window, queue: nil) { [weak self] notice in
                MainActor.assumeIsolated { self?.notifications.append(notice.name) }
            })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { self.run() }
    }

    private func run() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self), IsWindowVisible(hwnd),
              GetForegroundWindow() == hwnd else {
            check(false, "fixture owns the foreground HWND")
            finish()
            return
        }
        var monitor = MONITORINFO()
        monitor.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        guard GetMonitorInfoW(MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONEAREST)), &monitor) else {
            check(false, "the fixture resolves its actual monitor")
            finish()
            return
        }

        _ = ShowWindow(hwnd, SW_RESTORE)
        let work = monitor.rcWork
        _ = SetWindowPos(hwnd, nil, work.left + 80, work.top + 75, 620, 400, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
        let regular = nativeRect(hwnd)
        let style = GetWindowLongPtrW(hwnd, GWL_STYLE)
        let extended = GetWindowLongPtrW(hwnd, GWL_EXSTYLE)
        viewMenu.update()
        check(item.title == "Enter Full Screen" && viewMenu.performActionForItem(at: 0) &&
              window.styleMask.contains(.fullScreen) && layout.fullscreen,
              "the View menu activates the original WindowFullscreenLayout entry")
        check(matches(nativeRect(hwnd), monitor.rcMonitor) && !IsZoomed(hwnd) &&
              GetWindowLongPtrW(hwnd, GWL_STYLE) & LONG_PTR(WS_CAPTION) == 0,
              "fullscreen is borderless at the physical monitor bounds instead of maximized work area")
        viewMenu.update()
        check(item.title == "Exit Full Screen" && item.isEnabled,
              "the same View command validates its live exit title")
        let beforeProgrammaticMove = nativeRect(hwnd)
        window.setFrame(NSRect(x: 70, y: 70, width: 240, height: 160), display: true)
        check(matches(nativeRect(hwnd), beforeProgrammaticMove), "windowed frame requests cannot resize the fullscreen HWND")
        guard sendF11(to: hwnd) else {
            check(false, "the guarded Win32 F11 event was delivered")
            finish()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) {
            self.check(!self.window.styleMask.contains(.fullScreen) && !self.layout.fullscreen &&
                       self.matches(self.nativeRect(hwnd), regular) && GetWindowLongPtrW(hwnd, GWL_STYLE) == style &&
                       GetWindowLongPtrW(hwnd, GWL_EXSTYLE) == extended,
                       "physical F11 dispatches through View and restores regular native bounds and styles (callbacks \(self.callbacks), frame \(self.nativeRect(hwnd)), expected \(regular))")
            if self.window.styleMask.contains(.fullScreen) { _ = self.viewMenu.performActionForItem(at: 0) }
            self.checkMaximized(hwnd, monitor: monitor)
        }
    }

    private func checkMaximized(_ hwnd: HWND, monitor: MONITORINFO) {
        _ = ShowWindow(hwnd, SW_MAXIMIZE)
        let maximized = nativeRect(hwnd)
        var before = WINDOWPLACEMENT()
        before.length = UINT(MemoryLayout<WINDOWPLACEMENT>.size)
        var after = before
        let readBefore = GetWindowPlacement(hwnd, &before)
        let toggled = viewMenu.performActionForItem(at: 0)
        let entered = toggled && window.styleMask.contains(.fullScreen) && matches(nativeRect(hwnd), monitor.rcMonitor)
        let left = viewMenu.performActionForItem(at: 0)
        let readAfter = GetWindowPlacement(hwnd, &after)
        check(readBefore && entered && left && readAfter && IsZoomed(hwnd) &&
              matches(nativeRect(hwnd), maximized) && matches(after.rcNormalPosition, before.rcNormalPosition),
              "fullscreen restores maximized mode, its work-area frame, and saved normal placement (zoomed \(IsZoomed(hwnd)), actual \(nativeRect(hwnd)), expected \(maximized))")

        let transitions = ["willEnter:false", "didEnter:true", "willExit:true", "didExit:false"]
        let eventNames = [NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                          NSWindow.willExitFullScreenNotification, NSWindow.didExitFullScreenNotification]
        check(callbacks == transitions + transitions && notifications == eventNames + eventNames,
              "delegate callbacks and notifications each fire once in Cocoa order (callbacks \(callbacks), notifications \(notifications.map(\.rawValue)))")

        hideDuringWillEnter = true
        window.toggleFullScreen(nil)
        check(Array(callbacks.suffix(2)) == ["willEnter:false", "failedEnter:false"] &&
              notifications.last == NSWindow.willEnterFullScreenNotification &&
              !window.styleMask.contains(.fullScreen) && !layout.fullscreen,
              "a window hidden during entry reports failure without publishing fullscreen (last callbacks \(callbacks.suffix(2)))")
        checkOriginalTabSwitcherPanel(owner: hwnd)
    }

    private func checkOriginalTabSwitcherPanel(owner: HWND) {
        hideDuringWillEnter = false
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)

        let panel = TabSwitcherPanel()
        let frame = window.frame
        panel.setFrame(NSRect(x: frame.midX - 100, y: frame.midY - 60, width: 200, height: 120), display: true)
        panel.backgroundColor = .windowBackgroundColor
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        guard let handle = panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else {
            check(false, "the original TabSwitcherPanel opened a real HWND")
            finish()
            return
        }
        check(IsWindowVisible(handle) && GetWindow(handle, UINT(GW_OWNER)) == owner &&
              GetForegroundWindow() == owner && window.styleMask.contains(.fullScreen),
              "the original TabSwitcherPanel appears above fullscreen and leaves its browser window foreground")
        check(panel.animationBehavior == .none, "the original TabSwitcherPanel requests no window animation")
        panel.animationBehavior = .default

        // MainWindowController detaches and hides its retained panel, then attaches it again next time.
        window.removeChildWindow(panel)
        panel.orderOut(nil)
        let hidden = !IsWindowVisible(handle) && GetWindow(handle, UINT(GW_OWNER)) == nil
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        check(hidden && panel.nativeWindowHandle == UnsafeMutableRawPointer(handle) && IsWindowVisible(handle) &&
              GetWindow(handle, UINT(GW_OWNER)) == owner && GetForegroundWindow() == owner,
              "the original tab-switcher workflow hides, detaches and reuses the same nonactivating window")
        panel.close()
        // Close is delivered through WinHost's posted UI-thread message.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            self.check(!IsWindow(handle) && panel.nativeWindowHandle == nil && self.window.childWindows == nil,
                       "closing the retained panel destroys its HWND and clears the owner's attachment")
            self.window.toggleFullScreen(nil)
            self.finish()
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        record("willEnter", event: .willEnter)
        if hideDuringWillEnter { window.orderOut(nil) }
    }
    func windowDidEnterFullScreen(_ notification: Notification) { record("didEnter", event: .didEnter) }
    func windowWillExitFullScreen(_ notification: Notification) { record("willExit", event: .willExit) }
    func windowDidExitFullScreen(_ notification: Notification) { record("didExit", event: .didExit) }
    func windowDidFailToEnterFullScreen(_ sender: NSWindow) { record("failedEnter", event: .didFailToEnter) }

    private func record(_ label: String, event: WindowFullscreenLayout.Event) {
        let full = window.styleMask.contains(.fullScreen)
        callbacks.append("\(label):\(full)")
        layout.window(event, styleMaskFullscreen: full)
    }

    private func sendF11(to hwnd: HWND) -> Bool {
        guard GetForegroundWindow() == hwnd else { return false }
        var pressed = INPUT()
        pressed.type = DWORD(INPUT_KEYBOARD)
        pressed.ki.wVk = WORD(VK_F11)
        var released = pressed
        released.ki.dwFlags = DWORD(KEYEVENTF_KEYUP)
        var inputs = [pressed, released]
        return SendInput(2, &inputs, Int32(MemoryLayout<INPUT>.size)) == 2
    }

    private func nativeRect(_ hwnd: HWND) -> RECT {
        var rect = RECT()
        _ = GetWindowRect(hwnd, &rect)
        return rect
    }

    private func matches(_ lhs: RECT, _ rhs: RECT) -> Bool {
        lhs.left == rhs.left && lhs.top == rhs.top && lhs.right == rhs.right && lhs.bottom == rhs.bottom
    }

    private func check(_ condition: Bool, _ name: String) {
        lines.append((condition ? "PASS " : "FAIL ") + name)
    }

    private func finish() {
        for observer in observation { NotificationCenter.default.removeObserver(observer) }
        let passed = lines.count == 12 && lines.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { lines.append("PASS framework integration finished") }
        let text = lines.joined(separator: "\n") + "\n"
        print(text)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        window.close()
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let check = WindowFullscreenChecks()
    NSApplication.shared.delegate = check
    withExtendedLifetime(check) { NSApplication.shared.run() }
}
