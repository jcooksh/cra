import AppKit
import Foundation
import WinSDK

@MainActor
final class LoadingIndicatorChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let bar = LoadingIndicatorView(frame: NSRect(x: 80, y: 120, width: 250, height: 24))
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.addSubview(bar)
        guard PlatformWindow(window: window).open(title: "Original Cra loading indicator", maximized: true) else {
            finish()
            return
        }
        Task { await checkAnimation() }
    }

    private func checkAnimation() async {
        try? await Task.sleep(for: .milliseconds(300))
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            finish()
            return
        }
        bar.layout()
        check(pixel(at: 0) == 0, "The original loading indicator is hidden before navigation")
        bar.setPhase(.waiting, animated: false)
        try? await Task.sleep(for: .milliseconds(110))
        let first = pixel(at: 0)
        try? await Task.sleep(for: .milliseconds(400))
        let bright = pixel(at: 0)
        check(first >= 0 && bright > first + 50 && pixel(at: 35) == 0,
              "The real waiting pulse brightens a narrow pill")
        bar.setPhase(.loading, animated: true)
        try? await Task.sleep(for: .milliseconds(150))
        check(pixel(at: 33) > 50 && pixel(at: 67) == 0, "Basic bounds animation widens the foreground track")
        try? await Task.sleep(for: .milliseconds(350))
        check(pixel(at: -52) > 0 && pixel(at: 52) > pixel(at: -52) + 50,
              "The original keyframes move the bright segment along the track")
        bar.setPhase(.hidden, animated: true)
        try? await Task.sleep(for: .milliseconds(120))
        let fading = pixel(at: 0)
        check(fading > 20 && fading < 194, "The original finish interpolates foreground opacity")
        try? await Task.sleep(for: .milliseconds(300))
        check(pixel(at: 0) == 0, "Completed animations return to the hidden model value")
        finish()
    }

    private func pixel(at x: CGFloat) -> Int {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return -1 }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return -1 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = bar.convert(NSPoint(x: bar.bounds.midX + x, y: bar.bounds.midY), to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
        return color == 0xFFFFFFFF ? -1 : Int(color & 255)
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 6 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = LoadingIndicatorChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
