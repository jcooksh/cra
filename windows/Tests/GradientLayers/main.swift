@_spi(WindowsDrawing) import CoreGraphics
import AppKit
import Foundation
import WinSDK

private struct Pixel: Equatable {
    let red: Int
    let green: Int
    let blue: Int
    let alpha: Int
}

@MainActor
final class GradientChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 850, height: 500),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let bubble = CaptureBubble(frame: NSRect(x: 185, y: 150, width: 354, height: 65))
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(white: 0.64, alpha: 1).cgColor
        root.addSubview(bubble)
        bubble.show(true)
        guard PlatformWindow(window: window).open(title: "Original Cra capture hint gradient", maximized: true) else { finish(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) {
            self.verifyBitmap()
            self.verifyViewMask()
            self.verifyCapture()
            self.finish()
        }
    }

    private func verifyBitmap() {
        let size = CGSize(width: 160, height: 100)
        let layer = CAGradientLayer()
        layer.frame.size = size
        layer.startPoint = CGPoint(x: 0.25, y: 0.5)
        layer.endPoint = CGPoint(x: 0.75, y: 0.5)
        layer.locations = [0, 0.25, 1]
        layer.colors = [NSColor.black.cgColor, NSColor.white.cgColor, NSColor.black.cgColor]
        if let image = render(layer, scale: 1) {
            let outside = pixel(image, 20, 50)
            let stop = pixel(image, 60, 50)
            let halfway = pixel(image, 90, 50)
            check(outside?.red == 0 && stop.map { $0.red > 246 } == true &&
                  halfway.map { (110...145).contains($0.red) } == true && pixel(image, 90, 15) == halfway,
                  "Native bitmap axial endpoints and nonuniform stop coordinates match")
        } else { check(false, "Obtained a native axial gradient bitmap") }

        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 1)
        layer.locations = nil
        layer.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        if let image = render(layer, scale: 2) {
            let x = pixel(image, 240, 100)?.alpha ?? -100
            let y = pixel(image, 160, 150)?.alpha ?? -200
            let diagonal = pixel(image, 240, 150)?.alpha ?? 255
            check(image.width == 320 && image.height == 200 && (120...135).contains(x) &&
                  abs(x - y) < 3 && diagonal < x - 35,
                  "2x radial gradient preserves independent elliptical axes and alpha")
        } else { check(false, "Obtained a native radial gradient bitmap") }

        layer.type = .conic
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        layer.colors = [NSColor.black.cgColor, NSColor.white.cgColor]
        if let image = render(layer, scale: 1) {
            let upper = pixel(image, 80, 90)?.red ?? -1
            let left = pixel(image, 30, 50)?.red ?? -1
            let lower = pixel(image, 80, 10)?.red ?? -1
            check((56...70).contains(upper) && (120...132).contains(left) && (182...199).contains(lower),
                  "Conic phase advances counterclockwise from endPoint in unflipped space")
        } else { check(false, "Obtained a native conic gradient bitmap") }

        let owner = CALayer()
        owner.bounds = CGRect(origin: .zero, size: size)
        owner.opacity = 0.5
        let fill = CALayer()
        fill.frame = owner.bounds
        fill.backgroundColor = NSColor.white.cgColor
        fill.opacity = 0.5
        let mask = CAGradientLayer()
        mask.frame = fill.bounds
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.clear.cgColor, NSColor.white.cgColor]
        fill.mask = mask
        owner.addSublayer(fill)
        if let image = render(owner, scale: 1) {
            let left = pixel(image, 20, 50)?.alpha ?? -1
            let right = pixel(image, 140, 50)?.alpha ?? -1
            check((6...10).contains(left) && (53...59).contains(right),
                  "Gradient mask multiplies alpha with both nested layer opacities (\(left), \(right))")
        } else { check(false, "Obtained a native soft-mask bitmap") }
    }

    private func verifyViewMask() {
        // A sidebar-style mask is attached to a view and covers its descendants.
        let owner = NSView(frame: NSRect(x: 20, y: 20, width: 100, height: 40))
        owner.wantsLayer = true
        let child = NSView(frame: owner.bounds)
        child.wantsLayer = true
        child.layer?.backgroundColor = NSColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor
        owner.addSubview(child)
        window.contentView?.addSubview(owner)
        defer { owner.removeFromSuperview() }

        let mask = CAGradientLayer()
        // Extending beyond the owner exercises the mask's coordinate conversion.
        mask.frame = CGRect(x: -20, y: 0, width: 140, height: 40)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.locations = [0, 0.25, 0.75, 1]
        owner.layer?.mask = mask

        func alphas() -> [Int]? {
            guard let rep = owner.bitmapImageRepForCachingDisplay(in: owner.bounds) else { return nil }
            owner.cacheDisplay(in: owner.bounds, to: rep)
            guard let bytes = rep.bitmapData else { return nil }
            let y = rep.pixelsHigh / 2
            return [0.1, 0.5, 0.9].map { fraction in
                let x = min(rep.pixelsWide - 1, Int(CGFloat(rep.pixelsWide) * fraction))
                return Int(bytes[y * rep.bytesPerRow + x * 4 + 3])
            }
        }

        mask.colors = [NSColor.white.cgColor, NSColor.white.cgColor,
                       NSColor.white.cgColor, NSColor.white.cgColor]
        let closed = alphas()
        check(closed.map { $0.allSatisfy { $0 >= 245 } } == true,
              "Opaque gradient mask preserves the view's child across its bounds (\(String(describing: closed)))")

        mask.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor,
                       NSColor.white.cgColor, NSColor.white.cgColor]
        let open = alphas()
        check(open.map { $0[0] <= 10 && (100...155).contains($0[1]) && $0[2] >= 245 } == true,
              "Overhanging gradient mask applies clear, translucent and opaque alpha to a child (\(String(describing: open)))")
    }

    private func verifyCapture() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "Original capture bubble rendered on the maximized primary foreground")
            return
        }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        func sample(x: CGFloat, y: CGFloat) -> Pixel {
            let point = bubble.convert(NSPoint(x: x, y: y), to: nil)
            let c = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
            return Pixel(red: Int(c & 255), green: Int((c >> 8) & 255), blue: Int((c >> 16) & 255), alpha: 255)
        }
        let left = sample(x: -38, y: 27)
        let right = sample(x: 392, y: 30)
        let background = sample(x: -145, y: 30)
        check(left.red > left.blue + 2 && right.blue > right.red + 2 &&
              left.red < background.red && right.blue < background.blue,
              "Original capture bubble paints distinct radial glows outside its card (\(left), \(right), \(background))")
        let rim = sample(x: 85, y: 0.5)
        let interior = sample(x: 85, y: 5)
        let corner = sample(x: 0, y: 0.5)
        check(interior.red >= 251 && interior.green >= 251 && rim.green < interior.green && corner.red < 220,
              "Original capture bubble limits the axial tint to the rounded one-point rim (\(rim), \(interior), \(corner))")
    }

    private func render(_ layer: CALayer, scale: CGFloat) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(layer.bounds.width * scale), height: Int(layer.bounds.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Pixel? {
        guard (0..<image.width).contains(x), (0..<image.height).contains(y) else { return nil }
        let i = ((image.height - 1 - y) * image.width + x) * 4
        let bytes = image.windowsBGRA
        return Pixel(red: Int(bytes[i + 2]), green: Int(bytes[i + 1]), blue: Int(bytes[i]), alpha: Int(bytes[i + 3]))
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 8 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = GradientChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
