@_spi(WindowsDrawing) import AppKit
@_spi(WindowsDrawing) import CoreGraphics
import Foundation
import WinSDK

private struct RGB: Equatable {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { (self.r, self.g, self.b) = (r, g, b) }
}

private let atlas: [[RGB]] = [
    [RGB(255, 0, 0), RGB(0, 255, 0), RGB(0, 0, 255)],
    [RGB(0, 255, 255), RGB(255, 255, 255), RGB(255, 128, 0)],
    [RGB(128, 0, 255), RGB(255, 255, 0), RGB(128, 128, 128)]
]
private let black = RGB(0, 0, 0)

private func bitmap() -> CGImage {
    var pixels = Data()
    for row in atlas {
        for _ in 0..<6 { for color in row { for _ in 0..<10 { pixels.append(contentsOf: [color.b, color.g, color.r, 255]) } } }
    }
    return CGImage(width: 30, height: 18, alphaInfo: .premultipliedFirst, windowsBGRA: pixels)
}

private func artwork() -> NSImage? {
    let width = 30, height = 18, stride = 92
    var data = Data()
    func append(_ value: UInt32, bytes: Int) {
        for byte in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * byte))) }
    }
    append(0x4D42, bytes: 2)
    for value in [54 + stride * height, 0, 54, 40, width, -height] {
        append(UInt32(truncatingIfNeeded: value), bytes: 4)
    }
    append(1, bytes: 2)
    append(24, bytes: 2)
    for value in [0, stride * height, 0, 0, 0, 0] { append(UInt32(value), bytes: 4) }
    for row in atlas {
        for _ in 0..<6 {
            for color in row { for _ in 0..<10 { data.append(contentsOf: [color.b, color.g, color.r]) } }
            data.append(contentsOf: [0, 0])
        }
    }
    return NSImage(data: data)
}

private final class FlippedBitmapView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class BitmapChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private var results: [String] = []
    private let canvas = NSView(frame: NSRect(x: 30, y: 40, width: 100, height: 100))
    private let flipped = FlippedBitmapView(frame: NSRect(x: 160, y: 40, width: 100, height: 100))
    private let cover = NowPlayingCoverView(radius: 12)
    private let group = CALayer()
    private let nested = CALayer()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView, let artwork = artwork() else { finish(); return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        canvas.wantsLayer = true
        canvas.layer?.masksToBounds = true
        canvas.layer?.contents = bitmap()
        canvas.layer?.contentsScale = 2
        canvas.setBoundsOrigin(NSPoint(x: 12, y: 7))
        root.addSubview(canvas)

        flipped.wantsLayer = true
        group.frame = CGRect(x: 10, y: 10, width: 60, height: 60)
        group.bounds.origin = CGPoint(x: 4, y: 6)
        nested.frame = CGRect(x: 11, y: 12, width: 44, height: 40)
        nested.contents = artwork
        nested.contentsGravity = .center
        nested.contentsScale = 2
        group.addSublayer(nested)
        flipped.layer?.addSublayer(group)
        root.addSubview(flipped)

        cover.frame = NSRect(x: 280, y: 40, width: 60, height: 60)
        cover.image = artwork
        root.addSubview(cover)
        guard PlatformWindow(window: window).open(title: "Cra native layer bitmap placement", maximized: true) else { finish(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { self.checkRendering() }
    }

    private func checkRendering() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              let layer = canvas.layer else { finish(); return }

        check(pixel(canvas, 7, 90) == atlas[0][0] && pixel(canvas, 94, 9) == atlas[2][2],
              "Resize covers the view-backed layer's nonzero bounds")
        layer.contentsGravity = .resizeAspect
        check(pixel(canvas, 50, 90) == black && pixel(canvas, 50, 50) == atlas[1][1],
              "Aspect fit leaves visible letterboxing")
        layer.contentsGravity = .resizeAspectFill
        check(pixel(canvas, 27, 49) == atlas[1][1] && pixel(canvas, 2, 49) == atlas[1][0],
              "Aspect fill crops the centered image to the layer")
        layer.contentsGravity = .center
        check(pixel(canvas, 50, 50) == atlas[1][1] && pixel(canvas, 40, 50) == black,
              "Center honors pixel-to-point contentsScale without stretching")

        check(pixel(flipped, 39, 33) == atlas[0][1] && pixel(flipped, 39, 38) == atlas[2][1] &&
              pixel(flipped, 25, 35) == black,
              "Nested bitmap uses top-down orientation, ancestor bounds origin and native size")
        group.opacity = 0.5
        nested.opacity = 0.5
        let blended = pixel(flipped, 39, 36)
        // GDI+ CompositingQualityHighQuality blends in linear light, then encodes the
        // resulting quarter-white coverage back to sRGB for the window's pixels.
        let encodedQuarterWhite = (1.055 * pow(0.25, 1 / 2.4) - 0.055) * 255
        let blendDescription = blended.map { "\($0.r),\($0.g),\($0.b)" } ?? "missing"
        check(blended.map { abs(Double($0.r) - encodedQuarterWhite) < 6 && $0.r == $0.g && $0.g == $0.b } == true,
              "Nested contents multiply parent and child opacity (sample \(blendDescription))")

        layer.contentsGravity = .resize
        layer.contentsCenter = CGRect(x: 1.0 / 3.0, y: 1.0 / 3.0, width: 1.0 / 3.0, height: 1.0 / 3.0)
        check(pixel(canvas, 2, 98) == atlas[0][0] && pixel(canvas, 12, 98) == atlas[0][1] &&
              pixel(canvas, 98, 98) == atlas[0][2] && pixel(canvas, 2, 12) == atlas[1][0] &&
              pixel(canvas, 12, 2) == atlas[2][1] && pixel(canvas, 67, 89) == atlas[1][1],
              "Nine-slice preserves fixed edge and corner pixels and stretches only its center bands")

        check(pixel(cover, 30, 49) == atlas[0][1] && pixel(cover, 1, 59) == black,
              "Original NowPlayingCoverView crops artwork through its rounded root layer")
        cover.fallback = artwork()
        cover.image = nil
        check(pixel(cover, 30, 30) == atlas[1][1] && pixel(cover, 30, 49) != atlas[0][1],
              "Original NowPlayingCoverView draws a nested fallback when artwork clears")
        cover.fallback = nil
        layer.contents = nil
        check(pixel(cover, 30, 30) != atlas[1][1] && pixel(canvas, 50, 50) == black,
              "Clearing root and nested contents invalidates the old pixels")
        checkOrdering(in: layer)
        finish()
    }

    private func checkOrdering(in parent: CALayer) {
        let red = CALayer(), green = CALayer()
        red.frame = parent.bounds
        green.frame = parent.bounds
        red.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        green.backgroundColor = CGColor(red: 0, green: 1, blue: 0, alpha: 1)
        parent.insertSublayer(red, at: 0)
        parent.insertSublayer(green, below: red)
        let first = pixel(canvas, 50, 50)
        parent.insertSublayer(green, above: red)
        let second = pixel(canvas, 50, 50)
        parent.insertSublayer(red, at: 1)
        let stayedBehind = parent.sublayers?.first === red
        parent.insertSublayer(red, at: UInt32.max)
        check(first == RGB(255, 0, 0) && second == RGB(0, 255, 0) && stayedBehind &&
              pixel(canvas, 50, 50) == first && parent.sublayers?.count == 2,
              "Indexed and sibling insertion reorder overlapping pixels without duplicating layers")

        let other = CALayer(), missing = CALayer()
        other.insertSublayer(red, below: nil)
        other.insertSublayer(green, above: nil)
        other.insertSublayer(red, below: missing)
        check(parent.sublayers == nil && green.superlayer === other && other.sublayers?.last === red &&
              pixel(canvas, 50, 50) == black,
              "Reparenting clears the old pixels and empty child list; missing sibling appends")
    }

    private func pixel(_ view: NSView, _ x: CGFloat, _ y: CGFloat) -> RGB? {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return nil }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return nil }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = view.convert(NSPoint(x: view.bounds.minX + x, y: view.bounds.minY + y), to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
        guard color != 0xFFFFFFFF else { return nil }
        return RGB(UInt8(truncatingIfNeeded: color), UInt8(truncatingIfNeeded: color >> 8), UInt8(truncatingIfNeeded: color >> 16))
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 12 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = BitmapChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
