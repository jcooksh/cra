@_spi(WindowsDrawing) import CoreGraphics
import AppKit
import Foundation
import QuartzCore
import WinSDK

@MainActor
final class LayerTransformChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 720, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let mark = CAShapeLayer()
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        verifyGeometry()
        guard let root = window.contentView else { return finish() }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        mark.frame = CGRect(x: 47, y: 43, width: 14, height: 14)
        mark.path = SidebarPlusMark.path
        mark.lineWidth = SidebarPlusMark.lineWidth
        mark.lineCap = .round
        mark.strokeColor = NSColor.white.cgColor
        let canvas = CALayer()
        canvas.frame = CGRect(x: 0, y: 0, width: 110, height: 100)
        canvas.addSublayer(mark)
        let samples = [(54,50), (58,54), (59,50), (54,55), (58,46), (50,54)]
        SidebarPlusMark.turn(mark, open: false, animated: false)
        let closed = alphaSamples(samples, in: canvas)
        SidebarPlusMark.turn(mark, open: true, animated: false)
        let open = alphaSamples(samples, in: canvas)
        // Native Quartz uses [255, 0, 255, 255, 0, 0] and [255, 254, 0, 0, 211, 211].
        check(closed.count == 6 && open.count == 6 &&
              [0,2,3].allSatisfy { closed[$0] > 190 } && [1,4,5].allSatisfy { closed[$0] < 20 } &&
              [0,1,4,5].allSatisfy { open[$0] > 150 } && [2,3].allSatisfy { open[$0] < 40 },
              "Original sidebar glyph matches the native Quartz + and × strokes (\(closed), \(open))")
        SidebarPlusMark.turn(mark, open: false, animated: false)
        root.layer?.addSublayer(mark)
        guard PlatformWindow(window: window).open(title: "Original Cra animated sidebar mark", maximized: true) else { return finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { self.startSpring() }
    }

    private func verifyGeometry() {
        let translation = CATransform3DMakeTranslation(37, 15, 2)
        let scale = CATransform3DMakeScale(2, 3, 4)
        let rotation = CATransform3DMakeRotation(.pi / 4, 2, 0, 0)
        check(CATransform3DConcat(translation, scale).m41 == 74 && CATransform3DConcat(scale, translation).m41 == 37 &&
              CATransform3DScale(translation, 2, 3, 4).m41 == 37 && CATransform3DTranslate(scale, 37, 15, 2).m41 == 74 &&
              !CATransform3DIsAffine(rotation) && abs(rotation.m23 - sqrt(0.5)) < 1e-12,
              "Matrix order and normalized X-axis rotation match Quartz")
        let parent = CALayer()
        parent.bounds = CGRect(x: 8, y: 5, width: 150, height: 100)
        parent.position = CGPoint(x: 75, y: 50)
        parent.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        parent.sublayerTransform = CATransform3DMakeScale(1.7, 0.7, 1)
        let child = CALayer()
        child.bounds = CGRect(x: 4, y: 2, width: 20, height: 14)
        child.position = CGPoint(x: 65, y: 30)
        child.anchorPoint = CGPoint(x: 0.2, y: 0.75)
        child.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1)
        parent.addSublayer(child)
        let frame = child.frame
        check(abs(frame.minX - 61.5) < 1e-9 && abs(frame.minY - 26) < 1e-9 &&
              abs(frame.width - 14) < 1e-9 && abs(frame.height - 20) < 1e-9 &&
              parent.hitTest(CGPoint(x: 108.15, y: 15)) === child && parent.hitTest(CGPoint(x: 10, y: 10)) == nil,
              "Anchor, bounds origin, nested scaling and inverse hit test match Quartz (\(frame))")
    }

    private func alphaSamples(_ points: [(Int, Int)], in layer: CALayer) -> [Int] {
        guard let bitmap = CGContext(data: nil, width: 110, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        layer.render(in: bitmap)
        guard let image = bitmap.makeImage() else { return [] }
        return points.map { x, y in Int(image.windowsBGRA[((99-y) * 110 + x) * 4 + 3]) }
    }

    private func startSpring() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish() }
        let before = [pixel(hwnd, 59, 50), pixel(hwnd, 58, 54)]
        SidebarPlusMark.turn(mark, open: true, animated: true)
        let duration = mark.animation(forKey: "turn")?.duration ?? 0
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(54)) {
            let angle = self.mark.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0
            self.check(angle < -0.17 && angle > -1.1 && abs(angle + .pi / 4) > 0.015 &&
                       abs(duration - 0.46877507591421413) < 0.02,
                       "Original spring presents an intermediate angle (\(angle) rad, \(duration) s)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) {
            let final = (self.mark.presentation() ?? self.mark).value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0
            let after = [self.pixel(hwnd, 59, 50), self.pixel(hwnd, 58, 54)]
            self.check(abs(final + .pi / 4) < 1e-9 && self.mark.animation(forKey: "turn") == nil &&
                       before[0] > 180 && before[1] < 50 && after[0] < 60 && after[1] > 150,
                       "Maximized primary HWND repaints from + to × and releases the finished spring (\(before), \(after))")
            self.finish()
        }
    }

    private func pixel(_ hwnd: HWND, _ x: CGFloat, _ y: CGFloat) -> Int {
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return -1 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((x * scale).rounded()), Int32(((window.frame.height - y) * scale).rounded()) - 1)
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
    let checks = LayerTransformChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
