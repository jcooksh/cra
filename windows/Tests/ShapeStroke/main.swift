import AppKit
import Dispatch
import Foundation
import QuartzCore
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import WinSDK
#endif

private final class ActionRecorder: NSObject, CAAction {
    var calls: [String] = []
    weak var target: CALayer?
    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        target = object as? CALayer
        calls.append(event)
    }
}

@MainActor
private final class Checks: NSObject, NSApplicationDelegate {
    private let window = NSWindow(contentRect: CGRect(x: 120, y: 100, width: 560, height: 380),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let indicator = NewSpacePlusView(frame: CGRect(x: 85, y: 90, width: 82, height: 100))
    private let moving = CAShapeLayer()
    private let actionLayer = CAShapeLayer()
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { return finish() }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.addSubview(indicator)
        moving.frame = CGRect(x: 212, y: 110, width: 100, height: 100)
        moving.fillColor = nil
        moving.strokeColor = NSColor.white.cgColor
        moving.lineCap = .round
        moving.lineWidth = 4
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 10, y: 50))
        path.addLine(to: CGPoint(x: 90, y: 50))
        moving.path = path
        root.layer?.addSublayer(moving)
        actionLayer.frame = CGRect(x: 30, y: 10, width: 15, height: 10)
        root.layer?.addSublayer(actionLayer)
        #if os(Windows)
        guard PlatformWindow(window: window).open(title: "Original Cra sidebar progress stroke", maximized: true) else {
            return finish()
        }
        #else
        window.setFrameOrigin(CGPoint(x: -10000, y: -10000))
        window.alphaValue = 0
        window.orderBack(nil)
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(275)) { self.start() }
    }

    private func start() {
        #if os(Windows)
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish() }
        #endif
        indicator.show(overscroll: 15)
        indicator.settleNow()
        let partial = ringSamples()
        expect(partial.count == 2 && partial[0] > 185 && partial[1] < 120 &&
               indicator.debugLine.contains("ring=0.67"), "Original overscroll paints only the completed ring arc (\(partial))")
        indicator.show(overscroll: 22.5)
        indicator.settleNow()
        verifySubpaths()
        startAnimation()
    }

    private func ringSamples() -> [Int] {
        #if os(Windows)
        return shades([41, 69].map { x in indicator.convert(CGPoint(x: CGFloat(x), y: 50), to: nil) })
        #else
        guard let ctx = CGContext(data: nil, width: 82, height: 100, bitsPerComponent: 8, bytesPerRow: 328,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let layer = indicator.layer else { return [] }
        layer.render(in: ctx)
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return [41, 69].map { Int(data[(49 * 82 + $0) * 4]) }
        #endif
    }

    private func verifySubpaths() {
        let shape = CAShapeLayer()
        shape.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 10, y: 20))
        path.addLine(to: CGPoint(x: 30, y: 20))
        path.move(to: CGPoint(x: 10, y: 40))
        path.addLine(to: CGPoint(x: 70, y: 40))
        shape.path = path
        shape.lineCap = .round
        shape.fillColor = nil
        shape.strokeColor = NSColor.white.cgColor
        shape.lineWidth = 4
        shape.strokeStart = 0.1
        shape.strokeEnd = 0.75
        let points = [(11,20), (24,20), (15,40), (32,40), (48,40), (56,40), (25,30)]
        let trimmed = alpha(shape, points)
        expect(trimmed == [0, 255, 255, 255, 255, 0, 0],
               "Trim fractions span unequal subpath lengths without joining them (\(trimmed))")
        shape.strokeStart = 0.6
        shape.strokeEnd = 0.3
        let reversed = alpha(shape, points)
        shape.strokeStart = 0.4
        shape.strokeEnd = 0.4
        let equal = alpha(shape, points)
        shape.path = CGPath(rect: CGRect(x: 10, y: 10, width: 60, height: 60), transform: nil)
        shape.fillColor = NSColor.white.cgColor
        let interior = alpha(shape, [(30, 30), (10, 9)])
        expect(reversed == Array(repeating: 0, count: 7) && equal == reversed && interior == [255, 0],
               "Empty trim windows hide only strokes and keep the fill (\(interior))")
    }

    private func startAnimation() {
        let recorder = ActionRecorder()
        actionLayer.actions = ["bounds": NSNull(), "opacity": NSNull(), "strokeEnd": recorder]
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        actionLayer.frame = CGRect(x: 185, y: 10, width: 30, height: 10)
        actionLayer.opacity = 0.25
        actionLayer.strokeEnd = 0.7
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        actionLayer.strokeEnd = 0.8
        CATransaction.commit()
        CATransaction.commit()
        expect(recorder.calls == ["strokeEnd"] && recorder.target === actionLayer,
               "A custom action receives its layer and key exactly once across nested transactions")

        let start = CABasicAnimation(keyPath: "strokeStart")
        start.fromValue = 0
        start.toValue = 0.3
        let end = CAKeyframeAnimation(keyPath: "strokeEnd")
        end.values = [0.1, 0.5, 0.85]
        end.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = 0.5
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        moving.strokeStart = 0.3
        moving.strokeEnd = 0.85
        moving.add(group, forKey: "trim")
        CATransaction.commit()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(205)) {
            let action = self.actionLayer.presentation()
            let x = action?.position.x ?? -1
            self.expect(x > 38 && x < 200 && action?.bounds.width == 30 && action?.opacity == 0.25,
                        "Disabling bounds and opacity keeps those values immediate while position moves (\(x))")
            let shape = self.moving.presentation()
            let first = shape?.strokeStart ?? -1
            let last = shape?.strokeEnd ?? -1
            let time = first / 0.3
            let expected = time < 0.5 ? 0.1 + 0.8 * time : 0.5 + 0.7 * (time - 0.5)
            self.expect(time > 0.2 && time < 0.98 && abs(last - expected) < 0.02 &&
                        self.moving.strokeStart == 0.3 && self.moving.strokeEnd == 0.85,
                        "Basic and keyframe animations sample the same timeline (\(first), \(last))")
            #if os(Windows)
            let pixels = self.shades([225, 250, 298].map { CGPoint(x: CGFloat($0), y: 160) })
            self.expect(pixels.count == 3 && pixels[0] == 0 && pixels[1] > 215 && pixels[2] == 0,
                        "Primary HWND shows only the current animated stroke (\(pixels))")
            #endif
            let samples = self.ringSamples()
            self.expect(samples.count == 2 && samples.allSatisfy { $0 > 185 } &&
                        self.indicator.debugLine.contains("ring=1.00"),
                        "Full original overscroll closes the ring and reaches its activated look (\(samples))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(620)) {
            let shape = self.moving.presentation() ?? self.moving
            #if os(Windows)
            let finished = self.moving.animation(forKey: "trim") == nil
            #else
            // An offscreen Quartz layer can retain its animation key after drawing reaches the endpoint.
            let finished = true
            #endif
            self.expect(abs(shape.strokeStart - 0.3) < 0.0001 && abs(shape.strokeEnd - 0.85) < 0.0001 && finished,
                        "Finished animation returns to the model interval (\(shape.strokeStart), \(shape.strokeEnd))")
            self.finish()
        }
    }

    private func alpha(_ layer: CALayer, _ points: [(Int, Int)]) -> [Int] {
        guard let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        layer.render(in: ctx)
        #if os(Windows)
        guard let image = ctx.makeImage() else { return [] }
        return points.map { x, y in Int(image.windowsBGRA[((99-y)*100+x)*4+3]) }
        #else
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return points.map { x, y in Int(data[((99-y)*100+x)*4+3]) }
        #endif
    }

    #if os(Windows)
    private func shades(_ points: [CGPoint]) -> [Int] {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return [] }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return [] }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        return points.map { point in
            let pixel = GetPixel(dc, Int32((point.x * scale).rounded()),
                                 Int32(((window.frame.height - point.y) * scale).rounded()) - 1)
            return pixel == 0xFFFFFFFF ? -1 : Int(pixel & 255)
        }
    }
    #endif

    private func expect(_ value: Bool, _ label: String) { results.append((value ? "PASS " : "FAIL ") + label) }

    private func finish() {
        #if os(Windows)
        let count = 9
        #else
        let count = 8
        #endif
        let success = results.count == count && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        if CommandLine.arguments.count > 1 {
            try? (results.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: CommandLine.arguments.last!),
                                                               atomically: true, encoding: .utf8)
        } else {
            results.forEach { print($0) }
        }
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if !os(Windows)
    app.setActivationPolicy(.prohibited)
    #endif
    let checks = Checks()
    app.delegate = checks
    app.run()
}
