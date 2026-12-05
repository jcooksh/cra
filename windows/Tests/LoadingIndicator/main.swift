import AppKit
import Foundation
import WinSDK

private final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class LoadingIndicatorChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let container = FlippedContainer(frame: NSRect(x: 80, y: 120, width: 250, height: 24))
    private let bar = LoadingIndicatorView(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        container.wantsLayer = true
        root.addSubview(container)
        container.addSubview(bar)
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
        await checkBackingTransform()
        finish()
    }

    private func checkBackingTransform() async {
        guard let layer = container.layer, let root = window.contentView else { return }
        let layout = bar.convert(NSPoint(x: 125, y: 12), to: nil)
        check(layer.anchorPoint == .zero && root.hitTest(layout) === container,
              "Automatically backed views use AppKit's zero anchor and the original bar passes clicks through")
        layer.backgroundColor = NSColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor
        container.clipsToBounds = true
        let rotation = CATransform3DMakeRotation(.pi / 4, 0, 0, 1)
        layer.transform = CATransform3DConcat(rotation, CATransform3DMakeTranslation(360, 8, 0))
        bar.setPhase(.loading, animated: false)
        try? await Task.sleep(for: .milliseconds(190))
        let center = NSPoint(x: 520, y: 225)
        let barPixel = rgb(center)
        let fillPixel = rgb(NSPoint(x: 516, y: 229))
        check(barPixel != 0xFFFFFFFF && (barPixel & 0x00FF00) > 0 && fillPixel == 255 && rgb(layout) == 0 &&
              rgb(NSPoint(x: 440, y: 170)) == 0,
              "Original loading track and backing fill rotate together with the view's clip (\(barPixel), \(fillPixel))")
        check(bar.convert(NSPoint(x: 125, y: 12), to: nil) == layout &&
              root.hitTest(layout) === container && root.hitTest(center) !== container,
              "AppKit hit tests and layout stay in the NSView coordinate space during a backing transform")
    }

    private func pixel(at x: CGFloat) -> Int {
        let point = bar.convert(NSPoint(x: bar.bounds.midX + x, y: bar.bounds.midY), to: nil)
        let color = rgb(point)
        return color == 0xFFFFFFFF ? -1 : Int(color & 255)
    }

    private func rgb(_ point: NSPoint) -> UInt32 {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return 0xFFFFFFFF }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return 0xFFFFFFFF }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        return GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 9 && results.allSatisfy { $0.hasPrefix("PASS ") }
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
