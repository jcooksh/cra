#if CRA_COMPLETE_CORE
@testable import CraCore
#endif
import AppKit
import Foundation
import FrameworkTestSupport
import SwiftUI

// Test fixture using the original macOS classes as compiled from Sources/Cra.
// Win32 messages enter through the same HWND procedure as physical mouse input.
private final class FrameworkChecks {
    let window = NSWindow()
    lazy var native = PlatformWindow(window: window)
    let content = NSView(frame: .zero)
    let divider = SplitDraggerHandleView(frame: .zero)
    let tools = DevToolsResizeHandle(frame: .zero)
    let overlay = NSView(frame: .zero)
    let left = UUID(), right = UUID()
    var factor: CGFloat = 0.5
    var beforeDrag: SplitPaneLayout?
    var dragBegan = 0, dragEnded = 0, doubles = 0
    var splitDelta: CGFloat?
    var toolsDelta: CGFloat?
    var wheelLines: CGFloat?
    var colorPixel: UInt32?
    var monoPixel: UInt32?
    var pillPixel: UInt32?
    var libraryRendered = false
    #if CRA_COMPLETE_CORE
    var schedulerRuns = 0
    var cancelledTimerRan = false
    var queueReturnedToWindowThread = false
    let mainLoopChecks = MainLoopChecks()
    #endif
    var stage = 0, attempts = 0
    private var runningStage = false
    var caption = "Opening the original Swift views"
    var checks: [String] = []
    var failed = false
    var completed = false
    let resultFile: String?
    let markSize = 128
    let markX = 40, markY = 130

    init(resultFile: String?) { self.resultFile = resultFile }

    func run() -> Bool {
        window.contentView = content
        content.addSubview(tools)
        content.addSubview(divider)
        content.addSubview(overlay)
        overlay.isHidden = true
        divider.onDragBegan = { [unowned self] in dragBegan += 1; beforeDrag = layout() }
        divider.onDrag = { [unowned self] delta in
            splitDelta = delta
            if let new = beforeDrag?.dragging(dividerAfter: 0, by: delta).factors[left] {
                factor = new
                placeControls()
            }
        }
        divider.onDragEnded = { [unowned self] in dragEnded += 1; beforeDrag = nil }
        divider.onDoubleClick = { [unowned self] in doubles += 1; factor = 0.5; placeControls() }
        tools.onDrag = { [unowned self] in toolsDelta = $0 }
        native.didResize = { [unowned self] _ in placeControls() }
        native.didScroll = { [unowned self] in wheelLines = $0.sidebarWheelLines }
        native.didPaint = { [unowned self] in paint($0) }
        native.didTick = { [unowned self] in tick() }
        guard native.open(title: "Cra compatibility tests — original macOS Swift views", maximized: true) else { return false }
        #if CRA_COMPLETE_CORE
        MainActor.assumeIsolated {
            LiveScheduler.shared.after(0.10) { [weak self] in self?.schedulerRuns += 1 }
            let cancelled = LiveScheduler.shared.after(0.15) { [weak self] in self?.cancelledTimerRan = true }
            cancelled.cancel()
        }
        DispatchQueue.global().async { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.queueReturnedToWindowThread = Thread.isMainThread }
        }
        mainLoopChecks.start()
        #endif
        native.setTimer(milliseconds: 950)
        return PlatformWindow.run() == 0 && completed && !failed
    }

    func layout() -> SplitPaneLayout {
        var split = SplitPaneLayout(panes: [.init(id: left, factor: factor), .init(id: right, factor: 1-factor)],
                                    orientation: divider.orientation, containerSize: native.size)
        split.backingScaleFactor = native.scale
        return split
    }

    func placeControls() {
        content.frame = NSRect(origin: .zero, size: native.size)
        if let gap = layout().compute().gaps.first { divider.frame = gap }
        tools.frame = NSRect(x: content.bounds.width * 0.78, y: 0, width: 18, height: content.bounds.height)
        overlay.frame = tools.frame
        native.invalidate()
    }

    func px(_ n: CGFloat) -> Int32 { Int32((n * native.scale).rounded()) }
    private func readsCurrentInput() -> Bool {
        guard let handle = native.handle, testHoldInputState(handle) != 0 else { return false }
        func matches(pressed: Bool) -> Bool {
            let deadline = Date().addingTimeInterval(0.5)
            repeat {
                if NSEvent.modifierFlags.contains(.command) == pressed,
                   (NSEvent.pressedMouseButtons & 4 != 0) == pressed { return true }
                Thread.sleep(forTimeInterval: 0.005)
            } while Date() < deadline
            return false
        }
        let held = matches(pressed: true)
        testReleaseInputState()
        return matches(pressed: false) && held && NSEvent.doubleClickInterval > 0
    }

    @MainActor
    private func checkOverlayInput() {
        let center = NSPoint(x: floor(window.frame.width / 2), y: floor(window.frame.height / 2))
        let screen = window.convertPoint(toScreen: center)
        let overlay = NSPanel(contentRect: NSRect(x: screen.x - 80, y: screen.y - 60, width: 160, height: 120),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlay.ignoresMouseEvents = true
        overlay.hasShadow = false
        window.addChildWindow(overlay, ordered: .above)
        defer { window.removeChildWindow(overlay); overlay.close() }
        guard let base = window.nativeWindowHandle, let front = overlay.nativeWindowHandle,
              testShowPointer(base, px(center.x), px(window.frame.height - center.y)) != 0 else {
            check(false, "overlay and owner have live Windows handles")
            return
        }
        let local = overlay.mouseLocationOutsideOfEventStream
        check(abs(local.x - 80) <= 1 && abs(local.y - 60) <= 1, "overlay reads live cursor in window points")
        check(testWindowUnderPointer() == base, "opaque overlay passes mouse hit to underlying window")
        overlay.alphaValue = 0.6
        check(testWindowUnderPointer() == base, "fading overlay continues to pass mouse hits")
        overlay.ignoresMouseEvents = false
        check(testWindowUnderPointer() == front, "partly transparent overlay can receive mouse hits again")
        overlay.alphaValue = 1
        check(testWindowUnderPointer() == front, "opaque overlay stays interactive when fade completes")
    }

    func paint(_ dc: UnsafeMutableRawPointer) {
        func text(_ title: String, _ x: Int, _ y: Int, _ font: Int) {
            (Array(title.utf16) + [0]).withUnsafeBufferPointer {
                testDrawText(dc, $0.baseAddress, px(CGFloat(x)), px(CGFloat(y)), px(CGFloat(font)))
            }
        }
        text("Cra macOS source compatibility tests", 40, 36, 26)
        text(caption, 40, 84, 18)
        let scale = native.scale
        let markPixels = Int((CGFloat(markSize) * scale).rounded())
        func mark(_ mono: Bool, x: Int) -> UInt32? {
            // This renderer accepts device coordinates. Ask the source view for its
            // frame in pixels to match this HDC's device-space transform.
            let origin = px(CGFloat(x)), top = px(CGFloat(markY))
            guard WindowsSwiftUI.draw(BrandMark(size: CGFloat(markPixels), mono: mono), in: dc, x: origin, y: top) else { return nil }
            return testReadPixel(dc, origin + Int32(Double(markPixels) * 0.30), top + Int32(Double(markPixels) * 0.35))
        }
        libraryRendered = drawAndCheckLibraryRail(in: dc, x: px(40), y: px(300), scale: scale)
        colorPixel = mark(false, x: markX)
        monoPixel = mark(true, x: markX + markSize + 16)
        let r = divider.frame
        pillPixel = testReadPixel(dc, px(r.midX), px(content.bounds.height - r.midY))
    }

    func check(_ yes: Bool, _ detail: String) {
        if !yes { failed = true }
        let line = (yes ? "PASS " : "FAIL ") + detail
        checks.append(line)
        print(line)
        if let file = resultFile {
            try? (checks.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }

    func send(_ type: TestInput, at point: CGPoint) {
        guard let hwnd = native.handle else { return }
        let x = px(point.x), y = px(content.bounds.height - point.y)
        testSendInput(hwnd, type, x, y)
    }

    func near(_ actual: UInt32?, _ expected: UInt32) -> Bool {
        guard let actual, actual != UInt32.max else { return false }
        return [0, 8, 16].allSatisfy { abs(Int((actual >> $0) & 255) - Int((expected >> $0) & 255)) <= 3 }
    }

    func tick() {
        // Foundation can pump window messages while waiting for a child process.
        // Finish the current interaction before allowing another timer tick.
        guard !runningStage, let hwnd = native.handle else { return }
        runningStage = true
        defer { runningStage = false }
        if stage == 0 && testIsForeground(hwnd) == 0 && attempts < 15 {
            attempts += 1
            return
        }
        guard testIsForeground(hwnd) != 0, testWindowIsVisibleOnPrimary(hwnd) != 0 else {
            check(false, "test window must stay maximized and foreground on the primary monitor")
            native.close()
            return
        }
        let gap = CGPoint(x: divider.frame.midX, y: divider.frame.midY)
        let strip = CGPoint(x: tools.frame.midX, y: tools.frame.midY)
        switch stage {
        case 0:
            check(true, "foreground, maximized, primary monitor; scale \(native.scale)")
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            check(idle.isFinite && idle >= 0 && CGEventSource.secondsSinceLastEventType(
                .combinedSessionState, eventType: .leftMouseDown) == .infinity,
                "Windows session idle clock starts without a recorded Cra click")
            MainActor.assumeIsolated {
                for (passed, message) in checkViewAppearance(in: window) { check(passed, message) }
                for (passed, message) in checkViewGeometry() { check(passed, message) }
                for (passed, message) in checkColorBridge() { check(passed, message) }
                check(checkAppKitObservation(), "AppKit exposes Swift Observation and tracks selected item changes")
            }
            for monospaced in [false, true] {
                let font = monospaced ? NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
                                      : NSFont.systemFont(ofSize: 13.5, weight: .semibold)
                var ascent = 0.0, descent = 0.0, cap = 0.0, xHeight = 0.0
                let available = testFontGeometry(monospaced ? 400 : 600, monospaced ? 1 : 0,
                                                 &ascent, &descent, &cap, &xHeight) != 0
                let actual = [font.ascender, font.descender, font.capHeight, font.xHeight].map { $0 / font.pointSize }
                let measured = [ascent, descent, cap, xHeight]
                let matches = zip(actual, measured).allSatisfy { abs($0 - $1) < 0.015 }
                check(available && matches && font.leading.isFinite,
                      "AppKit font metrics match the native " + (monospaced ? "Consolas" : "Segoe UI Semibold") +
                      " baseline and glyph heights at fractional size (\(actual) vs \(measured))")
            }
            for (passed, message) in checkWeakCollections() { check(passed, message) }
            MainActor.assumeIsolated { checkOverlayInput() }
            check(readsCurrentInput(), "Live Windows Ctrl and middle-button state reaches the original AppKit queries")
            check(near(colorPixel, 0xf1645d), "original BrandMark color pixels \(String(describing: colorPixel))")
            check(libraryRendered, "all six original library icons paint, clip and composite on the native device context")
            check(near(monoPixel, 0), "original BrandMark monochrome pixels \(String(describing: monoPixel))")
            let notes = "📅 First https://zoom.us.example.org/, then (https://meet.google.com/abc-defg-hij)."
            check(CalendarPreview.meetingAddress(in: notes) == "https://meet.google.com/abc-defg-hij", "original calendar selects trusted meeting host from Unicode notes")
            check(CFGetTypeID(NSNumber(value: true)) == CFBooleanGetTypeID() &&
                  CFGetTypeID(NSNumber(value: 1)) != CFBooleanGetTypeID(), "Foundation distinguishes boxed boolean from numeric one")
            #if CRA_COMPLETE_CORE
            let boardName = NSPasteboard.Name(UUID().uuidString)
            let board = NSPasteboard(name: boardName)
            let text = "https://example.invalid/café/🦊"
            board.setString(text, forType: .string)
            let copied = NSPasteboard(name: boardName).string(forType: .string)
            check(PasteAndGo.outcome(typing: false, clipboard: copied) == .open(text)
                && PasteAndGo.outcome(typing: true, clipboard: copied) == .paste,
                "original Paste and Go reads the named board and respects text focus")
            board.clearContents()
            check(board.string(forType: .string) == nil, "clearing named clipboard removes its text")
            do {
                for (passed, message) in try checkOriginalPersistence() { check(passed, message) }
            } catch {
                check(false, "original persistence checks: \(error)")
            }
            do {
                for (passed, message) in try checkDocumentTypes() { check(passed, message) }
            } catch {
                check(false, "original document type checks: \(error)")
            }
            do {
                for (passed, message) in try checkCaptureAccess() { check(passed, message) }
            } catch {
                check(false, "original camera and microphone authorization checks: \(error)")
            }
            let icons = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("app-icons")
            MainActor.assumeIsolated {
                for (passed, message) in checkBezierDrawing() { check(passed, message) }
                for (passed, message) in checkTrackingEvents() { check(passed, message) }
                for (passed, message) in checkIconPixels(originalIcon: icons.appendingPathComponent("original.png")) {
                    check(passed, message)
                }
                do {
                    for (passed, message) in try checkWindowIcons(in: native, icons: icons) { check(passed, message) }
                } catch {
                    check(false, "native window icon checks: \(error)")
                }
            }
            check(schedulerRuns == 1 && !cancelledTimerRan && queueReturnedToWindowThread,
                  "original LiveScheduler timer and main-queue callback ran on the Windows UI thread, cancelled timer stayed silent")
            MainActor.assumeIsolated {
                for (passed, message) in checkDisplayAccessibility() { check(passed, message) }
            }
            let base = AppSettings()
            var local = base
            local.setAutoArchive(.never, profileID: nil, otherProfiles: [])
            var remote = base
            remote.warnBeforeQuitting = true
            let merged = SettingsMerge.merge(base: base, local: local, remote: remote)
            check(merged.autoArchive(profileID: nil) == .never && merged.warnBeforeQuitting,
                  "complete CraCore library merged independent local and remote settings")
            #endif
            for (passed, message) in compressionFixtureChecks() { check(passed, message) }
            caption = "Moving onto the split divider"
            _ = testShowPointer(hwnd, px(gap.x), px(content.bounds.height-gap.y))
            send(TestMove, at: gap)
        case 1:
            check(divider.hovered && window.cursor(at: gap).kind == .resizeLeftRight, "split divider hover and horizontal cursor")
            caption = "Holding the split divider"
            send(TestDown, at: gap)
            check(dragBegan == 1, "original split mouseDown invoked its drag callback")
            let clickAge = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
            check(clickAge >= 0 && clickAge < 1, "Cra's click age came from the dispatched Win32 button message")
        case 2:
            check(pillPixel != nil && pillPixel != 0xffffff && pillPixel != UInt32.max, "dragging paints the original divider pill")
            caption = "Dragging the divider 40 points"
            send(TestDrag, at: CGPoint(x: gap.x + 40, y: gap.y))
            check(abs((splitDelta ?? .infinity) - 40) <= 1 && factor > 0.5, "drag changed original SplitPaneLayout factors")
        case 3:
            #if CRA_COMPLETE_CORE
            mainLoopChecks.check(check)
            #endif
            send(TestUp, at: gap)
            check(dragEnded == 1, "mouse release ended the split drag")
            caption = "Double-clicking to restore equal widths"
            send(TestDoubleClick, at: gap)
            send(TestUp, at: gap)
            check(doubles == 1 && factor == 0.5, "original double-click reset")
        case 4:
            caption = "Dragging the DevTools resize handle"
            send(TestMove, at: strip)
            send(TestDown, at: strip)
            send(TestDrag, at: CGPoint(x: strip.x + 17, y: strip.y))
            send(TestUp, at: CGPoint(x: strip.x + 17, y: strip.y))
            check(abs((toolsDelta ?? .infinity) - 17) <= 1, "DevTools resize received 17-point event delta")
            tools.isHidden = true
            check(window.cursor(at: strip).kind == .arrow && content.hitTest(strip) !== tools, "hidden DevTools handle released cursor and hit area")
            tools.isHidden = false
        case 5:
            #if CRA_COMPLETE_CORE
            mainLoopChecks.watchdogShouldBeStopped()
            #endif
            caption = "Checking tooltips under an overlapping view"
            let screen = window.convertPoint(toScreen: strip)
            check(tools.isUncovered(atScreenPoint: screen), "original tooltip check found uncovered handle")
            overlay.isHidden = false
            check(!tools.isUncovered(atScreenPoint: screen), "cover suppresses original tooltip")
            overlay.isHidden = true
            send(TestHorizontalWheel, at: strip)
            var pager = WheelSpaceSwitch()
            let first = wheelLines.map { pager.step(dx: $0, inverted: false, at: 0) }
            send(TestHorizontalWheel, at: strip)
            let second = wheelLines.map { pager.step(dx: $0, inverted: false, at: 0.025) }
            check(first == 0 && second == 1, "two rightward Windows wheel notches page to the next original space")
        case 6:
            caption = "Dragging a horizontally stacked split"
            divider.orientation = .vertical
            factor = 0.5
            placeControls()
            let center = CGPoint(x: divider.frame.midX, y: divider.frame.midY)
            send(TestMove, at: center)
            check(window.cursor(at: center).kind == .resizeUpDown, "stacked split uses vertical cursor")
            send(TestDown, at: center)
            send(TestDrag, at: CGPoint(x: center.x, y: center.y - 24))
            send(TestUp, at: CGPoint(x: center.x, y: center.y - 24))
            check(abs((splitDelta ?? .infinity) - 24) <= 1, "downward drag maps to original AppKit coordinates")
        case 7:
            #if CRA_COMPLETE_CORE
            mainLoopChecks.checkStopped(check)
            MainActor.assumeIsolated {
                for (passed, message) in checkHostedQuit() { check(passed, message) }
            }
            #endif
            completed = true
            caption = failed ? "One or more checks failed. See the test log." : "Original Swift view and input checks passed."
            check(!failed, "framework integration finished")
        case 10:
            native.close()
        default: break
        }
        stage += 1
        native.invalidate()
    }
}

let args = CommandLine.arguments
guard args.contains("--self-test") else {
    print("Run CraFrameworkTests.exe --self-test [--result FILE] on the active Windows desktop.")
    exit(2)
}
let resultPath = args.firstIndex(of: "--result").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
let success = FrameworkChecks(resultFile: resultPath).run()
exit(success ? 0 : 1)
