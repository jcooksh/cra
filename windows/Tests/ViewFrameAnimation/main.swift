import AppKit
import Dispatch
import Foundation
import QuartzCore
#if os(Windows)
import WinSDK
#endif

@MainActor
private final class Checks: NSObject, NSApplicationDelegate {
    private let window = NSWindow(contentRect: CGRect(x: 120, y: 100, width: 640, height: 430),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let initial = CGRect(x: 40, y: 60, width: 90, height: 60)
    private let target = CGRect(x: 340, y: 60, width: 130, height: 80)
    private let implicit = NSView(frame: CGRect(x: 40, y: 180, width: 60, height: 50))
    private var region: SplitDropRegionView?
    private var events: [String] = []
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let root = window.contentView else { return finish() }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        let region = SplitDropRegionView(frame: initial, cornerRadius: 6)
        region.isDark = true
        region.alphaValue = 0
        self.region = region
        implicit.wantsLayer = true
        implicit.layer?.backgroundColor = NSColor.white.cgColor
        root.addSubview(region)
        root.addSubview(implicit)
        #if os(Windows)
        guard PlatformWindow(window: window).open(title: "Original Cra split drop animation", maximized: true) else {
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
        guard let region else { return finish() }
        #if os(Windows)
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish() }
        #endif
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.55
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            region.animateLayout(to: target)
            context.allowsImplicitAnimation = true
            implicit.frame.origin.x = 340
        } completionHandler: {
            self.events.append("opening")
        }
        CATransaction.flush()
        let point = region.convert(region.bounds.origin, to: nil)
        let expectedPoint = region.superview?.convert(target.origin, to: nil) ?? target.origin
        expect(region.frame == target && implicit.frame.minX == target.minX &&
               abs(point.x - expectedPoint.x) < 0.01 && abs(point.y - expectedPoint.y) < 0.01 && events.isEmpty,
               "AppKit commits model layout immediately and defers group completion (\(region.frame), \(implicit.frame), \(point) vs \(expectedPoint), \(events))")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(240)) { self.midpoint() }
    }

    private func midpoint() {
        guard let region, let drawn = region.layer?.presentation()?.frame,
              let ordinary = implicit.layer?.presentation()?.frame else { return finish() }
        let opacity = region.layer?.presentation()?.opacity ?? 0
        expect(drawn.minX > 125 && drawn.minX < 260 && drawn.width > 95 && drawn.width < 122 &&
               abs(drawn.minX - ordinary.minX) < 15 && opacity > 0.30 && opacity < 0.62 && events.isEmpty,
               "Original split region and implicit sibling present their interpolated frames (\(drawn), \(ordinary))")
        #if os(Windows)
        let middle = shade(CGPoint(x: drawn.midX, y: drawn.midY))
        let original = shade(CGPoint(x: initial.midX, y: initial.midY))
        let future = shade(CGPoint(x: target.midX, y: target.midY))
        expect(middle > 15 && original == 0 && future == 0,
               "The primary HWND paints the original card at its presented position (\(middle), \(original), \(future))")
        #endif
        let reverse = CGRect(x: 115, y: 60, width: 105, height: 65)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.17
            context.timingFunction = CAMediaTimingFunction(name: .linear)
            region.animateLayout(to: reverse)
        } completionHandler: { self.events.append("reverse") }
        let resumed = region.layer?.presentation()?.frame ?? .zero
        expect(region.frame == reverse && abs(resumed.minX - drawn.minX) < 36,
               "A retargeted frame resumes from the current presentation (\(resumed.minX))")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(420)) {
            self.expect(region.frame == reverse && self.events == ["reverse", "opening"],
                        "Both groups finish in order, including the original implicit sibling (\(self.events))")
            #if os(Windows)
            self.expect(self.shade(CGPoint(x: reverse.midX, y: reverse.midY)) > 38 &&
                        self.shade(CGPoint(x: self.target.midX, y: self.target.midY)) == 0,
                        "The completed drop region settles at its latest target")
            #endif
            self.cancel(region)
        }
    }

    private func cancel(_ region: SplitDropRegionView) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.5
            region.animateLayout(to: nil)
        } completionHandler: { self.events.append("cancelled") }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(85)) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                region.animateLayout(to: region.frame)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(70)) {
                let opacity = region.layer?.presentation()?.opacity ?? Float(region.alphaValue)
                self.expect(region.alphaValue == 1 && opacity > 0.99,
                            "A zero-duration assignment snaps to the new target (opacity \(opacity))")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(520)) {
                self.expect(self.events.filter { $0 == "cancelled" }.count == 1,
                            "The interrupted animation delivers one completion (\(self.events))")
                self.finish()
            }
        }
    }

    #if os(Windows)
    private func shade(_ point: CGPoint) -> Int {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return -1 }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return -1 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        let rgb = GetPixel(dc, Int32((point.x * scale).rounded()),
                           Int32(((window.frame.height - point.y) * scale).rounded()) - 1)
        return rgb == 0xFFFFFFFF ? -1 : Int(rgb & 255)
    }
    #endif

    private func expect(_ value: Bool, _ label: String) { results.append((value ? "PASS " : "FAIL ") + label) }

    private func finish() {
        #if os(Windows)
        let count = 8
        #else
        let count = 6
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
