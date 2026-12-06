@_spi(WindowsDrawing) import CoreGraphics
import AppKit
import Dispatch
import Foundation
import QuartzCore
import WinSDK

@MainActor
final class LayerTransactionChecks: NSApplicationDelegate, CAAnimationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let page = NSView(frame: NSRect(x: 80, y: 100, width: 260, height: 85))
    private var results: [String] = []
    private var completions: [String] = []
    private var animationEvents: [String] = []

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

    private func checkCorners() {
        guard let layer = page.layer else { return }
        layer.cornerRadius = 20
        layer.cornerCurve = .continuous
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let selected = !red(at: 1, y: 1) && !red(at: 258, y: 1) && red(at: 1, y: 83) && red(at: 258, y: 83)
        let bottomCorners = layer.maskedCorners
        layer.maskedCorners = []
        let square = red(at: 1, y: 1) && red(at: 258, y: 1)
        layer.maskedCorners = bottomCorners
        check(selected && square, "Page backing fill rounds only selected corners and can return to a square edge")
        let content = NSView(frame: page.bounds)
        content.wantsLayer = true
        content.layer?.backgroundColor = layer.backgroundColor
        page.addSubview(content)
        layer.masksToBounds = true
        let clipped = !red(at: 1, y: 1) && red(at: 1, y: 83)
        layer.masksToBounds = false
        check(clipped && red(at: 1, y: 1), "Only masksToBounds clips child content to the selected corners")
        content.removeFromSuperview()
    }

    private func checkCornerRaster() {
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 80)
        layer.backgroundColor = NSColor.white.cgColor
        layer.cornerRadius = 20
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMaxYCorner]
        func render() -> CGImage? {
            guard let context = CGContext(data: nil, width: 400, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.scaleBy(x: 4, y: 4)
            layer.render(in: context)
            return context.makeImage()
        }
        func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
            image.windowsBGRA[((image.height - 1 - y) * image.width + x) * 4 + 3]
        }
        guard let circular = render() else { return }
        layer.cornerCurve = .continuous
        guard let continuous = render() else { return }
        let circleEdge = (0..<160).first { alpha(circular, x: $0, y: 0) > 128 } ?? 0
        let continuousEdge = (0..<160).first { alpha(continuous, x: $0, y: 0) > 128 } ?? 0
        // At 4x the native Quartz profiles cross 50% around x=71 and x=85 respectively.
        check(abs(circleEdge - 71) < 9 && abs(continuousEdge - 85) < 9 && continuousEdge > circleEdge + 6 &&
              alpha(continuous, x: 4, y: 4) < 8 && alpha(continuous, x: 395, y: 315) < 8 &&
              alpha(continuous, x: 4, y: 315) > 247 && alpha(continuous, x: 395, y: 4) > 247,
              "Selective curves follow Quartz profiles while keeping the other corners square (\(circleEdge), \(continuousEdge))")
    }

    private func reveal() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "main maximized foreground desktop")
            finish()
            return
        }
        checkCorners()
        checkCornerRaster()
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
        check(page.layer?.mask?.maskedCorners == page.layer?.maskedCorners &&
              !red(at: 1, y: 1) && red(at: 1, y: 83),
              "Original reveal carries the page’s selected corners during motion")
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
            self.playGroup()
        }
    }

    private func playGroup() {
        guard let model = page.layer else { return finish() }
        let stage = CALayer()
        stage.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        model.addSublayer(stage)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.2, 0.5, 0.8]
        fade.keyTimes = [0, 0.5, 1]
        fade.duration = 0.10
        fade.beginTime = 0.14
        fade.autoreverses = true
        fade.fillMode = .both
        fade.timingFunction = CAMediaTimingFunction(name: .linear)
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = 20.0
        move.toValue = 120.0
        move.duration = 1
        move.beginTime = 0.1
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        let childGroup = CAAnimationGroup()
        childGroup.duration = 0.8
        childGroup.animations = [move]
        let group = CAAnimationGroup()
        group.duration = 0.5
        group.animations = [fade, childGroup]
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { self.completions.append("group") }
        stage.add(group, forKey: "nested")
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(65)) {
            let sample = stage.presentation()
            self.check(abs((sample?.opacity ?? 0) - 0.2) < 0.03 && abs((sample?.position.x ?? 0) - 20) < 2,
                       "Delayed keyframes fill backwards while a later child is still inactive")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(215)) {
            let sample = stage.presentation()
            let opacity = sample?.opacity ?? 0
            let x = sample?.position.x ?? 0
            self.check(opacity > 0.5 && opacity < 0.84 && x > 26 && x < 42 && self.completions.last != "group",
                       "Nested group samples distinct child timelines (opacity \(opacity), x \(x))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(295)) {
            let opacity = stage.presentation()?.opacity ?? 0
            self.check(opacity > 0.3 && opacity < 0.78, "Keyframes autoreverse within the group (opacity \(opacity))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(630)) {
            let sample = stage.presentation()
            let x = sample?.position.x ?? 0
            self.check(abs(x - 60) < 1 && abs((sample?.opacity ?? 0) - 0.2) < 0.03 &&
                       stage.animationKeys() == ["nested"] && self.completions.last == "group",
                       "Outer duration clips the long child and forwards fill survives transaction completion (x \(x))")
            stage.removeAnimation(forKey: "nested")
            self.check(stage.animation(forKey: "nested") == nil && stage.position.x == 20 && stage.opacity == 1,
                       "Removing the retained group restores model values")
            self.playOriginalMenuMotion()
        }
    }

    private func playOriginalMenuMotion() {
        guard let layer = page.layer else { finish(); return }
        let matrix = CATransform3DMakeTranslation(9, 13, 0)
        check(NSValue(caTransform3D: matrix).caTransform3DValue == matrix, "NSValue round trips a Quartz transform")
        let tip = CGPoint(x: 17, y: 38)
        ArcMenuMotion.animate(page, tip: tip, opening: true, delegate: nil)
        let scale = layer.animation(forKey: "creationMenuTransform") as? CABasicAnimation
        check((scale?.fromValue as? NSValue)?.caTransform3DValue.m11 == 0.95 &&
              (layer.presentation()?.transform.m11 ?? 1) < 1,
              "original menu opening samples its boxed scale around the arrow tip")
        ArcMenuMotion.animate(page, tip: tip, opening: false, delegate: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(240)) {
            self.check(self.animationEvents == ["start", "finished"] && layer.opacity == 0 &&
                       layer.animation(forKey: "creationMenuOpacity") == nil,
                       "original menu dismissal reports one finished callback after removing its fade")
            self.animationEvents.removeAll()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 1
            fade.beginTime = CACurrentMediaTime() + 5
            fade.delegate = self
            layer.add(fade, forKey: "cancelledBeforeStart")
            layer.removeAnimation(forKey: "cancelledBeforeStart")
            DispatchQueue.main.async {
                self.check(self.animationEvents == ["cancelled"], "removing a delayed fade sends a single unfinished callback")
                self.finish()
            }
        }
    }

    func animationDidStart(_ animation: CAAnimation) { animationEvents.append("start") }

    func animationDidStop(_ animation: CAAnimation, finished: Bool) {
        animationEvents.append(finished ? "finished" : "cancelled")
    }

    private func red(at x: CGFloat, y: CGFloat = 30) -> Bool {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return false }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return false }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = page.convert(NSPoint(x: x, y: y), to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
        return color & 255 > 200 && (color >> 8) & 255 < 100
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 21 && results.allSatisfy { $0.hasPrefix("PASS ") }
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
