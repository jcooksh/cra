import AppKit
import Dispatch
import Foundation
import WinHost
import WinSDK

@MainActor
final class WindowPresentationChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 100, y: 140, width: 740, height: 500),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    private var results: [String] = []
    private var pickedRow: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainWindowPresentation.configure(window)
        let shown = PlatformWindow(window: window).open(title: window.title, maximized: true)
        check(shown && window.title == "Cra" && window.minSize == NSSize(width: 640, height: 420),
              "use the original browser window configuration")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.exercise() }
    }

    private func exercise() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "main maximized foreground desktop")
            finish()
            return
        }
        let style = GetWindowLongPtrW(hwnd, GWL_STYLE)
        let controls: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        check(style & LONG_PTR(WS_CAPTION) == LONG_PTR(WS_CAPTION) && controls.allSatisfy {
            guard let button = window.standardWindowButton($0) else { return false }
            return !button.isHidden && !button.frame.isEmpty
        }, "Windows owns the genuine caption and its standard controls")
        var info = MINMAXINFO()
        withUnsafeMutablePointer(to: &info) { _ = SendMessageW(hwnd, UINT(WM_GETMINMAXINFO), 0, LPARAM(Int(bitPattern: $0))) }
        let scale = CGFloat(GetDpiForWindow(hwnd)) / 96
        check(CGFloat(info.ptMinTrackSize.x) >= 640 * scale && CGFloat(info.ptMinTrackSize.y) > 420 * scale,
              "native resize limit includes DPI and nonclient caption")
        _ = ShowWindow(hwnd, SW_RESTORE)
        let undersized = NSRect(origin: window.frame.origin, size: NSSize(width: 250, height: 160))
        window.setFrame(undersized, display: true)
        check(abs(window.frame.width - 640) < 2 && abs(window.frame.height - 420) < 2,
              "programmatic content resize is clamped on the real HWND")

        let unlocked = NSWorkspace.shared.windowsSessionIsLocked == false
        let observer = "CraSessionLockObserver".withCString(encodedAs: UTF16.self) { name -> HWND? in
            var previous: HWND? = nil
            while let candidate = FindWindowExW(nil, previous, name, nil) {
                var owner: DWORD = 0
                _ = GetWindowThreadProcessId(candidate, &owner)
                if owner == GetCurrentProcessId() { return candidate }
                previous = candidate
            }
            return nil
        }
        check(unlocked && observer.map { !IsWindowVisible($0) } == true,
              "Windows reports this interactive session unlocked and installs a hidden observer")
        if let observer {
            var session: DWORD = 0
            let belongs = ProcessIdToSessionId(GetCurrentProcessId(), &session)
            _ = SendMessageW(observer, UINT(WM_WTSSESSION_CHANGE), WPARAM(0x7), LPARAM(session))
            check(belongs && NSWorkspace.shared.windowsSessionIsLocked == false,
                  "a session notification refreshes from Windows instead of trusting a message payload")
            craStopObservingSessionLock()
            check(!IsWindow(observer), "session observer unregisters and destroys its native window")
        }
        exerciseTaggedRows()
        exerciseWindowLifetime()
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func exerciseTaggedRows() {
        let menu = NSView(frame: NSRect(x: 20, y: 20, width: 230, height: 80))
        let row = NSButton(title: "Back to previous page", target: self, action:
            Selector(WindowPresentationChecks.self, sender: NSButton.self) { target, sender in target.pickedRow = sender.tag })
        check(menu.tag == -1 && row.tag == -1 && NSTextField().tag == 0, "AppKit default view and control tags")
        row.tag = 4
        menu.addSubview(row)
        window.contentView?.addSubview(menu)
        menu.setAccessibilityRole(.menu)
        row.setAccessibilityRole(.menuItem)
        check(menu.viewWithTag(4) === row && menu.viewWithTag(-1) === menu && menu.viewWithTag(99) == nil,
              "find a menu row by its tag in the view hierarchy")
        check(row.accessibilityPerformPress() && pickedRow == 4 && menu.accessibilityRole() == .menu &&
              row.accessibilityRole() == .menuItem, "an accessible menu action delivers the selected row tag")
        menu.removeFromSuperview()
    }

    private func exerciseWindowLifetime() {
        let app = NSApplication.shared
        let frame = NSRect(x: 120, y: 120, width: 260, height: 160)
        let disposable = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        check(disposable.isReleasedWhenClosed && app.windows.contains { $0 === disposable } &&
              !app.orderedWindows.contains { $0 === disposable }, "unshown windows are registered outside native z-order")
        disposable.orderFront(nil)
        disposable.close()
        let panel = NSPanel(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        check(!panel.isReleasedWhenClosed, "panels default to reuse")
        let content = panel.contentView
        panel.orderFront(nil)
        panel.close()
        let owned = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        let controller = NSWindowController(window: owned)
        controller.close()
        check(!owned.isReleasedWhenClosed && controller.window === owned && app.windows.contains { $0 === owned },
              "assigning a window controller preserves its window across close")

        // Win32 dispatches a posted close request on its next message-loop turn.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [panel] in
            self.check(!disposable.isReleasedWhenClosed && !app.windows.contains { $0 === disposable } &&
                       disposable.nativeWindowHandle == nil, "closing a disposable window releases its application registration")
            self.check(app.windows.contains { $0 === panel } && panel.nativeWindowHandle == nil &&
                       !app.orderedWindows.contains { $0 === panel }, "retained closed panel stays registered without a native window")
            panel.orderFront(nil)
            self.check(panel.nativeWindowHandle != nil && panel.contentView === content &&
                       app.windows.filter { $0 === panel }.count == 1, "reopening a panel reuses its content and registration")
            panel.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak panel] in
                self.check(panel == nil, "application registry releases closed panels with their last Swift owner")
                self.finish()
            }
        }
    }

    private func finish() {
        let success = results.count == 17 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = WindowPresentationChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
