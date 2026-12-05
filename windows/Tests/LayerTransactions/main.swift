import AppKit
import Dispatch
import Foundation
import QuartzCore
import WinSDK

@MainActor
final class LayerTransactionChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let page = NSView(frame: NSRect(x: 80, y: 100, width: 260, height: 85))
    private var results: [String] = []
    private var completions: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        page.wantsLayer = true
        page.layer?.backgroundColor = NSColor(red: 0.9, green: 0.16, blue: 0.27, alpha: 1).cgColor
        root.addSubview(page)
        let displayed = PlatformWindow(window: window).open(title: "Original Cra page reveal transaction", maximized: true)
        check(displayed, "open Windows native renderer")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.reveal() }
    }

    private func reveal() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "main maximized foreground desktop")
            finish()
            return
        }
        let start = NSRect(x: 0, y: 0, width: 60, height: 85)
        let end = page.bounds
        CATransaction.begin()
        CATransaction.setCompletionBlock { self.completions.append("outer") }
        PageRevealMotion.reveal(page, from: start, to: end, duration: 0.4,
                                timing: CAMediaTimingFunction(name: .linear))
        CATransaction.flush()
        check(completions.isEmpty && page.layer?.mask != nil, "nested reveal stays attached until the enclosing transaction commits")
        CATransaction.commit()
        check(red(at: 25) && !red(at: 130), "original reveal clips pixels to the source edge")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(210)) {
            self.check(self.red(at: 130) && !self.red(at: 235) && self.completions.isEmpty,
                       "the native rounded-mask path exposes intermediate page pixels")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) {
            self.check(self.red(at: 235) && self.page.layer?.mask == nil && self.completions == ["outer"],
                       "completion removes the original mask after its animated endpoint")
            self.opacity()
        }
    }

    private func opacity() {
        guard let layer = page.layer else { finish(); return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        CATransaction.setCompletionBlock { self.completions.append("opacity") }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 0
        CATransaction.commit()
        CATransaction.commit()
        check(completions.last == "opacity" && !red(at: 25),
              "disableActions takes effect for the inner scope and completes immediately when idle")

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setCompletionBlock { self.completions.append("cancelled") }
        layer.opacity = 1
        CATransaction.commit()
        CATransaction.flush()
        check(completions.last == "opacity" && !red(at: 25), "opacity animates separately after the disabled scope ends")
        layer.removeAllAnimations()
        DispatchQueue.main.async {
            self.check(self.completions.last == "cancelled" && self.red(at: 25),
                       "removing a live layer animation immediately completes its transaction")
            self.finish()
        }
    }

    private func red(at x: CGFloat) -> Bool {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return false }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return false }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = page.convert(NSPoint(x: x, y: 30), to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
        return color & 255 > 200 && (color >> 8) & 255 < 100
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 8 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = LayerTransactionChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
