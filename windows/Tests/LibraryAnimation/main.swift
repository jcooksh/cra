import AppKit
import Foundation
import FrameworkTestSupport

@MainActor private final class LibraryAnimationTest {
    let window = NSWindow()
    let content = NSView()
    let glyph = LibraryGlyphView()
    let rails = LibraryRailIcon.allCases.map { LibraryRailIconView(icon: $0) }
    lazy var native = PlatformWindow(window: window)
    let receipt: URL?
    let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var begun: TimeInterval?
    private var cleared: TimeInterval?
    private var initialForegroundAttempts = 0
    private var renderedGlyph = false
    private var renderedRails = false
    private var observedGlyphInMotion = false
    private var observedRailInMotion = false
    private var cancelledOpenLink = false
    private var clockCheck: CADisplayLink?
    private var lastClockTarget: TimeInterval?
    private var clockSamples = 0
    private var clockWorked = true
    private var passedAt: TimeInterval?
    private var result: Bool?
    private var messages: [String] = []

    init(receipt: URL?) { self.receipt = receipt }

    func run() -> Bool {
        window.contentView = content
        content.addSubview(glyph)
        for rail in rails {
            rail.primary = NSColor(red: 0.87, green: 0.12, blue: 0.09, alpha: 1)
            rail.secondary = NSColor(red: 0.09, green: 0.74, blue: 0.31, alpha: 1)
            content.addSubview(rail)
        }
        native.didResize = { [unowned self] _ in placeViews() }
        native.didPaint = { [unowned self] dc in inspect(dc) }
        native.didTick = { [unowned self] in tick() }
        guard native.open(title: "Cra original Library animations", maximized: true) else {
            finish(false, "Windows could not show the original Library views.")
            return false
        }
        native.setTimer(milliseconds: 80)
        return PlatformWindow.run() == 0 && result == true
    }

    private func placeViews() {
        let h = native.size.height
        glyph.frame = NSRect(x: 44, y: h - 132, width: 52, height: 52)
        for (index, rail) in rails.enumerated() {
            rail.frame = NSRect(x: 114 + CGFloat(index) * 62, y: h - 132, width: 52, height: 52)
        }
    }

    private func inspect(_ dc: UnsafeMutableRawPointer) {
        let caption = passedAt == nil ? "Checking Cra's original Library animations" : "Cra Library animation checks passed"
        (Array(caption.utf16) + [0]).withUnsafeBufferPointer {
            testDrawText(dc, $0.baseAddress, Int32((44 * native.scale).rounded()),
                         Int32((35 * native.scale).rounded()), Int32((22 * native.scale).rounded()))
        }
        func windowPixels(_ rect: NSRect) -> (Int32, Int32, Int32, Int32) {
            func px(_ value: CGFloat) -> Int32 { Int32((native.scale * value).rounded()) }
            return (px(rect.minX), px(native.size.height - rect.maxY), px(rect.maxX), px(native.size.height - rect.minY))
        }
        func pixels(in view: NSView, where matches: (UInt32) -> Bool) -> Bool {
            let (left, top, right, bottom) = windowPixels(view.frame)
            guard right > left, bottom > top else { return false }
            for y in stride(from: top, to: bottom, by: 2) {
                for x in stride(from: left, to: right, by: 2) {
                    let value = testReadPixel(dc, x, y)
                    if value != UInt32.max && matches(value) { return true }
                }
            }
            return false
        }
        if !renderedGlyph {
            let (left, top, _, _) = windowPixels(glyph.frame)
            let backdrop = testReadPixel(dc, left, top)
            renderedGlyph = backdrop != UInt32.max && pixels(in: glyph) { $0 != backdrop }
        }
        if !renderedRails {
            renderedRails = rails.allSatisfy { rail in
                pixels(in: rail) { ($0 >> 16) & 255 > 160 && ($0 >> 8) & 255 < 130 && $0 & 255 < 130 }
                    && pixels(in: rail) { ($0 >> 8) & 255 > 145 && ($0 >> 16) & 255 < 130 && $0 & 255 < 155 }
            }
        }
        if begun != nil {
            observedGlyphInMotion = observedGlyphInMotion || (glyph.drawn.pose != LibraryGlyph.rest
                && glyph.drawn.pose != LibraryGlyph.hovered && glyph.framesSinceChange > 1)
            observedRailInMotion = observedRailInMotion || rails.allSatisfy {
                $0.drawnFrame > LibraryRailIcons.hoverStart && $0.drawnFrame < $0.icon.selectionEnd
                    && $0.framesSinceChange > 1
            }
        }
    }

    private func tick() {
        guard result == nil else { return }
        let now = CACurrentMediaTime()
        guard let hwnd = native.handle else { finish(false, "The visible Windows handle disappeared."); return }
        if let passedAt {
            if now - passedAt >= 3 { finish(true, nil) }
            return
        }
        guard let begun else {
            if !(testWindowIsVisibleOnPrimary(hwnd) != 0 && testIsForeground(hwnd) != 0 && renderedGlyph && renderedRails) {
                initialForegroundAttempts += 1
                if initialForegroundAttempts > 25 {
                    finish(false, "Original Library views lacked foreground or native pixels (glyph \(renderedGlyph), rail \(renderedRails)).")
                }
                return
            }
            self.begun = now
            messages.append("PASS original Library glyph and six rail views painted native pixels on the foreground Windows desktop")
            let clock = glyph.displayLink(target: self, selector: DisplayLinkSelector(LibraryAnimationTest.self) { test, link in
                test.checkClock(link)
            })
            clock.add(to: .main, forMode: .common)
            clockCheck = clock
            glyph.setHovered(true)
            rails.forEach { $0.playSelection() }
            if reducesMotion {
                guard rails.allSatisfy({ !$0.isPlaying }) else {
                    finish(false, "A rail view started a display link while Windows animation effects were disabled.")
                    return
                }
            } else if rails.contains(where: { !$0.isPlaying }) {
                finish(false, "A rail view did not start its translated display-link callback.")
            }
            return
        }
        if let cleared {
            guard now - cleared >= 0.2 else { return }
            if !reducesMotion && (!cancelledOpenLink || rails[0].isPlaying || rails[0].window != nil) {
                finish(false, "The original view did not cancel its live display link on detach.")
            } else {
                if !reducesMotion {
                    messages.append("PASS removing the original view invalidated its active display link")
                    content.addSubview(rails[0])
                }
                passedAt = now
                native.invalidate()
            }
            return
        }
        if now - begun < LibraryGlyph.settleTime + 0.12 {
            if now - begun > LibraryGlyph.settleTime { native.invalidate() }
            return
        }
        guard clockSamples == 6, clockWorked else {
            finish(false, "The native display clock failed monotonic main-thread timing (\(clockSamples) samples).")
            return
        }
        messages.append("PASS native display-link timestamps increased on the main Windows message thread")
        if reducesMotion {
            guard !observedGlyphInMotion, !observedRailInMotion, glyph.drawn.pose == LibraryGlyph.hovered else {
                finish(false, "The original views did not obey the live Windows Reduce Motion preference.")
                return
            }
            messages.append("PASS disabled Windows animation effects settle the original Cra views immediately")
        } else {
            guard observedGlyphInMotion, observedRailInMotion, glyph.drawn.pose == LibraryGlyph.hovered,
                  rails.allSatisfy({ !$0.isPlaying && $0.drawnFrame == $0.icon.selectionEnd }) else {
                finish(false, "The display-link animation did not progress and settle (glyph \(glyph.readout), rails \(rails.map(\.readout))).")
                return
            }
            messages.append("PASS original Library views used native refresh callbacks, painted intermediate frames, and settled")
            rails[0].playSelection()
            cancelledOpenLink = rails[0].isPlaying
            rails[0].removeFromSuperview()
        }
        cleared = now
    }

    private func checkClock(_ link: CADisplayLink) {
        let lead = link.targetTimestamp - link.timestamp
        let advanced = lastClockTarget.map { link.targetTimestamp > $0 } ?? true
        clockWorked = clockWorked && Thread.isMainThread && lead > 0 && lead < 1 && advanced
        lastClockTarget = link.targetTimestamp
        clockSamples += 1
        if clockSamples == 6 {
            link.invalidate()
            clockCheck = nil
        }
    }

    private func finish(_ succeeded: Bool, _ error: String?) {
        clockCheck?.invalidate()
        clockCheck = nil
        if let error { messages.append("FAIL " + error) }
        if succeeded { messages.append("PASS framework integration finished") }
        for line in messages { print(line) }
        do {
            if let receipt {
                try (messages.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
            }
            result = succeeded
        } catch {
            print("FAIL could not write the Library animation receipt: \(error.localizedDescription)")
            result = false
        }
        native.close()
    }
}

let args = CommandLine.arguments
let receipt = args.firstIndex(of: "--result").flatMap { index in
    args.indices.contains(index + 1) ? URL(fileURLWithPath: args[index + 1]) : nil
}
if args.contains("--result") && receipt == nil { exit(1) }
let passed = MainActor.assumeIsolated { LibraryAnimationTest(receipt: receipt).run() }
exit(passed ? 0 : 1)
