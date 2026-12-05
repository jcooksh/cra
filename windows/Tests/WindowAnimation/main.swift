import AppKit
import CraCore
import Dispatch
import Foundation
import QuartzCore
import WinSDK

@MainActor
final class WindowAnimationChecks: NSApplicationDelegate {
    private let host = NSWindow(contentRect: NSRect(x: 160, y: 160, width: 720, height: 500),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let panel = NSPanel(contentRect: NSRect(x: 200, y: 280, width: 270, height: 45),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var results: [String] = []
    private var positions: [CGFloat] = []
    private var start = NSRect.zero
    private var destination = NSRect.zero

    func applicationDidFinishLaunching(_ notification: Notification) {
        host.contentView?.wantsLayer = true
        host.contentView?.layer?.backgroundColor = NSColor.white.cgColor
        let shown = PlatformWindow(window: host).open(title: "Original Cra Find panel motion", maximized: true)
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = NSColor(red: 0.15, green: 0.42, blue: 0.8, alpha: 1).cgColor
        host.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        check(shown && panel.isVisible, "visible owned HWND for the original Find panel motion")
        _ = panel.addPlatformPresentationObserver { [weak self] in
            guard let self else { return }
            self.positions.append(self.panel.frame.minY)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.reveal() }
    }

    private func reveal() {
        guard let hwnd = host.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "main maximized foreground desktop")
            finish()
            return
        }
        start = panel.frame
        destination = start.offsetBy(dx: 0, dy: 180)
        let began: CFTimeInterval = CACurrentMediaTime()
        FindPanelMotion.move(panel, to: destination, revealingToolbar: true)
        check(panel.frame == start, "the original reveal animates instead of jumping to its destination")
        DispatchQueue.main.asyncAfter(deadline: .now() + ToolbarAutoHide.revealDuration + 0.075) {
            self.check(CACurrentMediaTime() > began && abs(self.panel.frame.minY - self.destination.minY) < 2 &&
                       self.positions.contains { $0 > self.start.minY + 4 && $0 < self.destination.minY - 4 },
                       "the original reveal moves the native panel through intermediate positions")
            self.hide()
        }
    }

    private func hide() {
        positions.removeAll()
        FindPanelMotion.move(panel, to: start, revealingToolbar: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + ToolbarAutoHide.hideDuration + 0.075) {
            self.check(abs(self.panel.frame.minY - self.start.minY) < 2 &&
                       self.positions.contains { $0 > self.start.minY + 4 && $0 < self.destination.minY - 4 },
                       "the original hide animates back to the actual starting frame")
            self.interrupt()
        }
    }

    private func interrupt() {
        let replacement = start.offsetBy(dx: 42, dy: 17)
        FindPanelMotion.move(panel, to: destination, revealingToolbar: true)
        panel.setFrame(replacement, display: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
            self.check(self.panel.alphaValue < 1 && self.panel.alphaValue > 0.77,
                       "window opacity advances using the requested easing curve")
            self.panel.alphaValue = 0.7
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(410)) {
            self.check(abs(self.panel.frame.minX - replacement.minX) < 2 &&
                       abs(self.panel.frame.minY - replacement.minY) < 2 && abs(self.panel.alphaValue - 0.7) < 0.01,
                       "an immediate frame and opacity update cancel their active animations")
            self.finish()
        }
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 6 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = WindowAnimationChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
