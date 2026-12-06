import AppKit
import Dispatch
import Foundation
import WinHost
import WinSDK

// Use independent desktop HWNDs to exercise WinEvent delivery across processes.
private func runCoverProcess(_ nonce: String) -> Never {
    let names = [nonce + "-left", nonce + "-right"]
    let windows = names.compactMap { title in
        "STATIC".withCString(encodedAs: UTF16.self) { className in
            title.withCString(encodedAs: UTF16.self) { windowName in
                CreateWindowExW(DWORD(WS_EX_NOACTIVATE), className, windowName, DWORD(WS_POPUP),
                                0, 0, 64, 64, nil, nil, GetModuleHandleW(nil), nil)
            }
        }
    }
    guard windows.count == names.count else { exit(1) }
    var message = MSG()
    while GetMessageW(&message, nil, 0, 0) {
        TranslateMessage(&message)
        DispatchMessageW(&message)
    }
    exit(0)
}

@MainActor
private final class OcclusionChecks: NSApplicationDelegate, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 720, height: 480),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
    private lazy var host = PlatformWindow(window: window)
    private let nonce = "Cra Occlusion " + UUID().uuidString
    private let child = Process()
    private var covers: [HWND] = []
    private var delegateStates: [Bool] = []
    private var notificationStates: [Bool] = []
    private var observer: NSObjectProtocol?
    private var lines: [String] = []

    private var visible: Bool { window.occlusionState.contains(.visible) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        record(!visible, "unopened NSWindow has no exposure")
        record(window.isOnActiveSpace, "ordering an unhosted window would use the active desktop")
        window.delegate = self
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                          object: window, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                if let self, (note.object as? NSWindow) === self.window {
                    self.notificationStates.append(self.visible)
                }
            }
        }
        MainWindowPresentation.configure(window)
        guard host.open(title: "Cra Window Occlusion Tests", maximized: true) else {
            record(false, "open original main window configuration")
            return finish()
        }
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--native-cover", nonce]
        do { try child.run() }
        catch {
            record(false, "launch separate cover process: \(error)")
            return finish()
        }
        Task { await waitToExercise() }
    }

    private func waitToExercise() async {
        for _ in 0..<20 {
            await compositorTurn()
            covers = ["-left", "-right"].compactMap { suffix in
                (nonce + suffix).withCString(encodedAs: UTF16.self) { FindWindowW(nil, $0) }
            }
            if covers.count == 2 { return await exercise() }
            if !child.isRunning { break }
        }
        record(false, "both external test windows became available")
        finish()
    }

    private func exercise() async {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return finish() }
        let primary = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY))
        record(GetForegroundWindow() == hwnd && IsZoomed(hwnd) &&
               MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONULL)) == primary && visible,
               "exposed, maximized original window is foreground on primary desktop")
        record(craWindowIsOnActiveDesktop(UnsafeMutableRawPointer(hwnd)) == 1 && window.isOnActiveSpace,
               "Windows virtual desktop manager identifies the active original window")
        record(covers.allSatisfy { handle in
            var owner: DWORD = 0
            GetWindowThreadProcessId(handle, &owner)
            return Int32(owner) == child.processIdentifier && owner != GetCurrentProcessId()
        }, "cover HWNDs come from the isolated child process")
        var rect = RECT()
        guard GetWindowRect(hwnd, &rect) else { return finish() }
        let half = (rect.right - rect.left) / 2
        let height = rect.bottom - rect.top
        let flags = UINT(SWP_NOACTIVATE | SWP_SHOWWINDOW)
        let topmost = HWND(bitPattern: -1)
        SetWindowPos(covers[0], topmost, rect.left, rect.top, half, height, flags)
        await compositorTurn()
        record(visible && delegateStates == [true], "partial cover keeps the original window visible")
        SetWindowPos(covers[1], topmost, rect.left + half, rect.top, rect.right - rect.left - half, height, flags)
        await compositorTurn()
        record(!visible && delegateStates == [true, false], "two external windows jointly occlude it without taking focus")
        SetWindowPos(covers[0], topmost, rect.left - 80, rect.top, half, height, flags)
        await compositorTurn()
        record(visible && delegateStates == [true, false, true], "external window motion uncovers a strip without activation")
        await exerciseTranslucency(hwnd, rect: rect)
    }

    private func exerciseTranslucency(_ hwnd: HWND, rect: RECT) async {
        _ = ShowWindowAsync(covers[0], SW_HIDE)
        _ = ShowWindowAsync(covers[1], SW_HIDE)
        let overlay = NSPanel(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlay.level = .floating
        overlay.alphaValue = 0.5
        overlay.orderFront(nil)
        if let covering = overlay.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) {
            SetWindowPos(covering, HWND(bitPattern: -1), rect.left, rect.top, rect.right - rect.left,
                         rect.bottom - rect.top, UINT(SWP_NOACTIVATE | SWP_SHOWWINDOW))
        }
        await compositorTurn()
        record(overlay.nativeWindowHandle != nil && visible && delegateStates == [true, false, true],
               "translucent AppKit cover leaves lower pixels exposed")
        overlay.alphaValue = 1
        await compositorTurn()
        record(!visible && delegateStates == [true, false, true, false], "opacity change makes the cover occlude")
        overlay.orderOut(nil)
        await compositorTurn()
        record(visible, "hidden cover exposes the original window")
        ShowWindow(hwnd, SW_MINIMIZE)
        await compositorTurn()
        record(!visible && IsIconic(hwnd), "native minimization clears window exposure")
        record(craWindowIsOnActiveDesktop(UnsafeMutableRawPointer(hwnd)) == 1 && window.isOnActiveSpace,
               "minimization leaves the window on the active virtual desktop")
        ShowWindow(hwnd, SW_MAXIMIZE)
        await compositorTurn()
        record(visible && delegateStates == [true, false, true, false, true, false, true] &&
               delegateStates == notificationStates,
               "restore exposes the window and each transition notifies delegate and observers once")
        finish()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        if (notification.object as? NSWindow) === window { delegateStates.append(visible) }
    }

    private func compositorTurn() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    private func record(_ passed: Bool, _ label: String) {
        lines.append((passed ? "PASS " : "FAIL ") + label)
    }

    private func finish() {
        if child.isRunning { child.terminate() }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        let success = lines.count == 14 && lines.allSatisfy { $0.hasPrefix("PASS ") }
        if success { lines.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (lines.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--native-cover" {
    runCoverProcess(CommandLine.arguments[2])
}
MainActor.assumeIsolated {
    let checks = OcclusionChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
