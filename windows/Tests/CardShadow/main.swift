@_spi(WindowsDrawing) import CoreGraphics
import AppKit
import Foundation
import WinSDK

@MainActor
final class CardShadowChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 720, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let cards = [
        CardShadowView(frame: NSRect(x: 40, y: 55, width: 120, height: 85)),
        CardShadowView(frame: NSRect(x: 220, y: 55, width: 200, height: 135))
    ]
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        for card in cards {
            root.addSubview(card)
            card.cornerRadius = 10
        }
        guard PlatformWindow(window: window).open(title: "Original Cra pane-card shadow", maximized: true) else { finish(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { self.verify() }
    }

    private func verify() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { finish(); return }

        let measure = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 140, height: 95),
                               styleMask: [.titled], backing: .buffered, defer: false)
        let card = CardShadowView(frame: NSRect(x: 0, y: 0, width: 140, height: 95))
        measure.contentView?.addSubview(card)
        card.cornerRadius = 10
        var edges: [Int] = []
        for scale: CGFloat in [1, 2] {
            measure.updatePlatformGeometry(contentFrameInScreen: measure.frame, backingScaleFactor: scale)
            guard card.layer?.contentsScale == scale, let image = card.layer?.contents as? CGImage else {
                check(false, "Original CardShadowView generated its \(scale)x image")
                continue
            }
            let pad = CardShadowView.pad
            let expected = Int((2 * card.cornerRadius + 1 + 2 * pad) * scale)
            let middle = CGFloat(image.width) / (2 * scale)
            let edge = alpha(image, middle, pad - 2, scale: scale)
            let outer = alpha(image, middle, 1, scale: scale)
            let interior = alpha(image, middle, middle, scale: scale)
            let top = alpha(image, middle, CGFloat(image.height) / scale - pad + 2, scale: scale)
            let cornerShadow = alpha(image, pad + 2, pad + 2, scale: scale)
            edges.append(edge)
            check(image.width == expected && image.height == expected && edge > 14 && edge < 70 &&
                  outer < edge && interior == 0 && edge > top && cornerShadow > 0,
                  "Original \(scale)x bitmap keeps a clear center and a rounded downward Gaussian (edge \(edge), outer \(outer), top \(top), corner \(cornerShadow), center \(interior))")
        }
        check(edges.count == 2 && abs(edges[0] - edges[1]) < 7, "1x and 2x preserve the logical blur profile")

        let small = cards[0]
        let large = cards[1]
        let below: CGFloat = CardShadowView.pad - 2
        let near = shade(small, x: small.bounds.midX, y: below)
        let stretched = shade(large, x: large.bounds.midX, y: below)
        check(near < 246 && near > 190 && abs(near - stretched) < 4 &&
              shade(large, x: large.bounds.midX, y: large.bounds.midY) == 255 &&
              shade(large, x: 0, y: 0) > stretched,
              "Physical original shadows preserve their edge width under nine-slice stretch (\(near), \(stretched))")
        checkBaseSpace()
        finish()
    }

    private func checkBaseSpace() {
        guard let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            check(false, "Created a Quartz-compatible shadow test bitmap")
            return
        }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 20, y: 30, width: 40, height: 40))
        ctx.setShadow(offset: CGSize(width: 200, height: 18), blur: 2,
                      color: CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.scaleBy(x: 2, y: 2)
        ctx.translateBy(x: -100, y: 0)
        ctx.fill(CGRect(x: 9, y: 11, width: 15, height: 8))
        ctx.restoreGState()
        ctx.fill(CGRect(x: 70, y: 60, width: 10, height: 10))
        guard let image = ctx.makeImage() else { check(false, "Captured the Quartz shadow test bitmap"); return }
        check(alpha(image, 32, 48, scale: 1) > 240 &&
              alpha(image, 18, 48, scale: 1) == 0 &&
              alpha(image, 32, 66, scale: 1) == 0 &&
              alpha(image, 76, 64, scale: 1) == 255 &&
              alpha(image, 76, 81, scale: 1) == 0,
              "Offscreen source projects through the clip in unscaled base space and restore clears its shadow")
    }

    private func alpha(_ image: CGImage, _ x: CGFloat, _ y: CGFloat, scale: CGFloat) -> Int {
        let column = Int((x * scale).rounded(.down))
        let row = image.height - 1 - Int((y * scale).rounded(.down))
        guard (0..<image.width).contains(column), (0..<image.height).contains(row) else { return -1 }
        return Int(image.windowsBGRA[(row * image.width + column) * 4 + 3])
    }

    private func shade(_ view: NSView, x: CGFloat, y: CGFloat) -> Int {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return -1 }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return -1 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = view.convert(NSPoint(x: x, y: y), to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
        return color == 0xFFFFFFFF ? -1 : Int(color & 255)
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 5 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = CardShadowChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
