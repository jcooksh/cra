import AppKit
import Dispatch
import Foundation
import WinSDK

private final class Ring: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(rect: bounds.insetBy(dx: 12, dy: 12)))
        path.windingRule = .evenOdd
        NSColor(srgbRed: 0.2, green: 0.45, blue: 0.9, alpha: 1).setFill()
        path.fill()
    }
}

private final class ContextShadows: NSView {
    var flippedForTest = false
    override var isFlipped: Bool { flippedForTest }
    override func draw(_ dirtyRect: NSRect) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.8)
        shadow.shadowOffset = NSSize(width: 0, height: -16)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.black.setFill()
        NSBezierPath(rect: NSRect(x: 16, y: bounds.midY - 4, width: 16, height: 8)).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.setFill()
        NSBezierPath(rect: NSRect(x: 49, y: bounds.midY - 4, width: 16, height: 8)).fill()
    }
}

@MainActor
final class AppKitShadowChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let view = NSView(frame: NSRect(x: 24, y: 142, width: 149, height: 106))
    private let ring = Ring(frame: NSRect(x: 24, y: 38, width: 68, height: 46))
    private let upright = ContextShadows(frame: NSRect(x: 26, y: 280, width: 82, height: 76))
    private let flipped = ContextShadows(frame: NSRect(x: 118, y: 280, width: 82, height: 76))
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        root.addSubview(view)
        view.addSubview(ring)
        view.wantsLayer = true
        applyShadow()
        flipped.flippedForTest = true
        root.addSubview(upright)
        root.addSubview(flipped)
        guard PlatformWindow(window: window).open(title: "Cra AppKit shadows", maximized: true) else {
            finish(); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in checkDrawing() }
    }

    private func applyShadow() {
        let supplied = NSShadow()
        view.shadow = supplied
        view.shadow?.shadowBlurRadius = 2
        view.shadow?.shadowOffset = NSSize(width: 0, height: -27)
        view.shadow?.shadowColor = NSColor(white: 0, alpha: 0.65)
        supplied.shadowOffset = .zero
        check(view.shadow !== supplied && view.layer?.shadowOffset.height == -27,
              "assigned shadow is copied and its mutations reach the backing layer")
    }

    private func checkDrawing() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "primary desktop foreground"); finish(); return
        }
        check(true, "primary desktop foreground")
        _ = UpdateWindow(hwnd)
        let childShadow = ring.convert(NSPoint(x: 4, y: -9), to: nil)
        let clearHole = ring.convert(NSPoint(x: 34, y: -4), to: nil)
        let emptyHost = view.convert(NSPoint(x: 122, y: 18), to: nil)
        let sourceColor = pixel(ring.convert(NSPoint(x: 4, y: 11), to: nil), hwnd: hwnd)
        let projected = red(pixel(childShadow, hwnd: hwnd))
        let hole = red(pixel(clearHole, hwnd: hwnd))
        let empty = red(pixel(emptyHost, hwnd: hwnd))
        check(projected < 190 && hole > 230 && empty > 245 && blue(sourceColor) > red(sourceColor) + 70,
              "shadow follows child drawing alpha, including the hole and empty host (\(projected), \(hole), \(empty))")

        let visualY = upright.frame.midY - 16
        func hasDirectShadow(_ sample: ContextShadows) -> Bool {
            let ink = pixel(NSPoint(x: sample.frame.minX + 24, y: visualY), hwnd: hwnd)
            let clear = pixel(NSPoint(x: sample.frame.minX + 56, y: visualY), hwnd: hwnd)
            return red(ink) > 240 && green(ink) < 185 && green(clear) > 245
        }
        check(hasDirectShadow(upright) && hasDirectShadow(flipped),
              "direct NSShadow uses base coordinates and saved state in both orientations")

        view.shadow = nil
        _ = UpdateWindow(hwnd)
        check(red(pixel(childShadow, hwnd: hwnd)) > 245, "removing NSView.shadow erases the projection")
        finish()
    }

    private func pixel(_ point: NSPoint, hwnd: HWND) -> DWORD {
        guard let dc = GetDC(hwnd) else { return CLR_INVALID }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        return GetPixel(dc, Int32((point.x * scale).rounded()),
                        Int32(((window.frame.height - point.y) * scale).rounded()))
    }

    private func red(_ pixel: DWORD) -> UInt32 { pixel & 0xff }
    private func green(_ pixel: DWORD) -> UInt32 { (pixel >> 8) & 0xff }
    private func blue(_ pixel: DWORD) -> UInt32 { (pixel >> 16) & 0xff }

    private func check(_ passed: Bool, _ label: String) {
        results.append((passed ? "PASS " : "FAIL ") + label)
    }

    private func finish() {
        let success = results.count == 5 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = AppKitShadowChecks()
    NSApplication.shared.delegate = test
    NSApplication.shared.run()
}
