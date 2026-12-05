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
        finish()
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 7 && results.allSatisfy { $0.hasPrefix("PASS ") }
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
