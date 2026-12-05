import AppKit
import Foundation
import QuartzCore
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import WinSDK
#endif

@MainActor
private func implicitShadowSamples() -> ([Int], Int, Int)? {
    let root = CALayer()
    root.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    let layer = CALayer()
    layer.frame = CGRect(x: 30, y: 30, width: 40, height: 40)
    layer.backgroundColor = CGColor(red: 0, green: 1, blue: 0, alpha: 0.5)
    layer.shadowColor = NSColor.black.cgColor
    layer.shadowOpacity = 0.5
    layer.shadowRadius = 4
    layer.shadowOffset = CGSize(width: 3, height: -5)
    root.addSublayer(layer)
    guard let samples = alphaSamples(root, points: [(45, 20), (45, 23), (45, 26), (45, 29), (42, 76)]) else { return nil }
    layer.masksToBounds = true
    guard let clipped = alphaSamples(root, points: [(45, 20)])?.first else { return nil }
    layer.masksToBounds = false
    layer.shadowOpacity = 0
    guard let cleared = alphaSamples(root, points: [(45, 20)])?.first else { return nil }
    return (samples, clipped, cleared)
}

@MainActor
private func alphaSamples(_ layer: CALayer, points: [(Int, Int)]) -> [Int]? {
    guard let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    layer.render(in: ctx)
    #if os(Windows)
    guard let image = ctx.makeImage() else { return nil }
    return points.map { x, y in Int(image.windowsBGRA[((99-y)*100+x)*4+3]) }
    #else
    guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    return points.map { x, y in Int(data[((99-y)*100+x)*4+3]) }
    #endif
}

#if os(Windows)
@MainActor
private final class Checks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: CGRect(x: 120, y: 100, width: 620, height: 400),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let shell = LinkSummaryShellView(frame: .zero)
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { return finish() }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        shell.frame = CGRect(x: 90, y: 100, width: 120, height: 80)
        shell.layer?.backgroundColor = NSColor.white.cgColor
        root.addSubview(shell)
        guard PlatformWindow(window: window).open(title: "Original Cra link preview shadow", maximized: true) else {
            return finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(320)) { self.check() }
    }

    private func check() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish() }
        let below = shade(hwnd, x: 60, y: -2)
        let above = shade(hwnd, x: 60, y: 82)
        let far = shade(hwnd, x: 60, y: -35)
        expect(shell.layer?.shadowPath != nil && below < 247 && above > below + 5 && far == 255,
               "Original link preview projects a soft native shadow outside its backing view (\(below), \(above), \(far))")
        shell.layer?.shadowColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        expect(shade(hwnd, x: 60, y: -2) == 255 && shade(hwnd, x: 60, y: -2, channel: 8) < 247,
               "Shadow color changes its tint while preserving the projected edge")
        shell.layer?.shadowOpacity = 0
        expect(shade(hwnd, x: 60, y: -2) == 255, "Clearing original shadow opacity repaints its old footprint")

        if let (samples, clipped, cleared) = implicitShadowSamples() {
            let reference = [8, 23, 42, 57, 0]
            expect(zip(samples, reference).allSatisfy { abs($0 - $1) <= 5 } && clipped == 0 && cleared == 0,
                   "Implicit source alpha, Gaussian blur and clipping match native Quartz (\(samples), \(clipped), \(cleared))")
        }
        cutout()
        finish()
    }

    private func cutout() {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let layer = CALayer()
        layer.frame = CGRect(x: 25, y: 20, width: 36, height: 36)
        layer.shadowOpacity = 0.5
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 36)
        layer.shadowColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: 36, height: 36))
        path.move(to: CGPoint(x: 10, y: 10))
        path.addLine(to: CGPoint(x: 10, y: 26))
        path.addLine(to: CGPoint(x: 26, y: 26))
        path.addLine(to: CGPoint(x: 26, y: 10))
        path.closeSubpath()
        layer.shadowPath = path
        root.addSublayer(layer)
        let points = [(30, 72), (43, 74), (30, 36)]
        let cutout = alphaSamples(root, points: points)
        expect(cutout.map { abs($0[0] - 128) <= 3 && $0[1] == 0 && $0[2] == 0 } == true,
               "Explicit winding cutout casts its path without drawing that path as content (\(cutout ?? []))")
        layer.shadowOffset = CGSize(width: 18, height: 0)
        layer.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        let rotated = alphaSamples(root, points: [(27, 65), (60, 67), (68, 49)])
        expect(rotated.map { abs($0[0] - 128) <= 3 && abs($0[1] - 128) <= 3 && $0[2] == 0 } == true,
               "Shadow offset follows the layer's local transform (\(rotated ?? []))")
    }

    private func shade(_ hwnd: HWND, x: CGFloat, y: CGFloat, channel: UInt32 = 0) -> Int {
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return -1 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = shell.convert(CGPoint(x: x, y: y), to: nil)
        let scale = window.backingScaleFactor
        let pixel = GetPixel(dc, Int32((point.x * scale).rounded()),
                             Int32(((window.frame.height - point.y) * scale).rounded()) - 1)
        return pixel == 0xFFFFFFFF ? -1 : Int((pixel >> channel) & 255)
    }

    private func expect(_ value: Bool, _ detail: String) { results.append((value ? "PASS " : "FAIL ") + detail) }

    private func finish() {
        let success = results.count == 6 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        try? (results.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: CommandLine.arguments.last!),
                                                            atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = Checks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
#else
MainActor.assumeIsolated {
    let preview = LinkSummaryShellView(frame: .zero)
    preview.frame = CGRect(x: 90, y: 100, width: 120, height: 80)
    let layer = preview.layer
    let original = layer?.shadowPath?.boundingBox == CGRect(x: 0, y: 0, width: 120, height: 80) &&
        abs((layer?.shadowOpacity ?? 0) - 0.3) < 0.001 && layer?.shadowRadius == 10 &&
        layer?.shadowOffset == CGSize(width: 0, height: -4)
    print(original ? "PASS original preview layer configures its native shadow" : "FAIL original preview shadow configuration")
    guard let (samples, clipped, cleared) = implicitShadowSamples() else { exit(1) }
    let matches = zip(samples, [8, 23, 42, 57, 0]).allSatisfy { abs($0 - $1) <= 2 } && clipped == 0 && cleared == 0
    print(matches ? "PASS native implicit shadow" : "FAIL native implicit shadow", samples, clipped, cleared)
    exit(original && matches ? 0 : 1)
}
#endif
