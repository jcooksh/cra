import AppKit
import Foundation
#if os(Windows)
import FrameworkTestSupport
#endif

private final class InfoBarFixture {
    let window = NSWindow()
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 460))
    let checks = InfoBarChecks(topInset: 24)

    init() {
        window.contentView = root
        checks.install(in: root)
        place(size: root.bounds.size)
    }

    func place(size: NSSize) {
        root.frame = NSRect(origin: .zero, size: size)
        checks.place(in: size)
    }

    func verify(send: (Bool, NSPoint) -> Void) throws -> [String] {
        try checks.verify(in: window, send: send)
    }
}

#if os(Windows)
private struct PaintEvidence {
    let message: Bool
    let button: Bool
    let close: Bool

    var passed: Bool { message && button && close }
    var detail: String { "message=\(message), raised button=\(button), close glyph=\(close)" }
}

private func paintedEvidence(_ fixture: InfoBarFixture, in dc: UnsafeMutableRawPointer, native: PlatformWindow) -> PaintEvidence? {
    guard let frames = fixture.checks.paintedFrames() else { return nil }
    let background = NSColor.windowBackgroundColor
    let backgroundRGB = [background.red, background.green, background.blue].map { Int(($0 * 255).rounded()) }

    func hasInk(_ frame: NSRect, contrast: Int) -> Bool {
        let left = Int32((frame.minX * native.scale).rounded(.up))
        let right = Int32((frame.maxX * native.scale).rounded(.down))
        let top = Int32(((native.size.height - frame.maxY) * native.scale).rounded(.up))
        let bottom = Int32(((native.size.height - frame.minY) * native.scale).rounded(.down))
        guard left < right, top < bottom else { return false }
        for y in top..<bottom {
            for x in left..<right {
                let rgb = testReadPixel(dc, x, y)
                if rgb == UInt32.max { continue }
                let color = [Int(rgb >> 16 & 255), Int(rgb >> 8 & 255), Int(rgb & 255)]
                let distance = zip(color, backgroundRGB).reduce(0) { $0 + abs($1.0 - $1.1) }
                if distance >= contrast { return true }
            }
        }
        return false
    }

    let barText = frames.message.insetBy(dx: 1, dy: 1)
    let buttonEdge = NSRect(x: frames.button.minX + 2, y: frames.button.maxY - 4,
                            width: frames.button.width - 4, height: 3)
    let x = frames.close.midX, y = frames.close.midY
    let closeArms = [
        NSRect(x: x - 6, y: y + 1, width: 5, height: 5),
        NSRect(x: x + 1, y: y + 1, width: 5, height: 5),
        NSRect(x: x - 6, y: y - 6, width: 5, height: 5),
        NSRect(x: x + 1, y: y - 6, width: 5, height: 5)
    ]
    return PaintEvidence(message: hasInk(barText, contrast: 50),
                         button: hasInk(buttonEdge, contrast: 16),
                         close: closeArms.allSatisfy { hasInk($0, contrast: 50) })
}

private func runWindows(result: URL?) -> Bool {
    let fixture = InfoBarFixture()
    let native = PlatformWindow(window: fixture.window)
    let startup = ProcessInfo.processInfo.systemUptime
    var shownSince: TimeInterval?
    var testedAt: TimeInterval?
    var evidence: PaintEvidence?
    var details: [String] = []
    var succeeded = false

    func finish(_ passed: Bool, _ message: String) {
        details.append(message)
        details.forEach { print($0) }
        do {
            if let result { try (details.joined(separator: "\n") + "\n").write(to: result, atomically: true, encoding: .utf8) }
            succeeded = passed
        } catch {
            print("FAIL could not write the InfoBar receipt: \(error.localizedDescription)")
        }
        native.close()
    }

    native.didResize = { fixture.place(size: $0) }
    native.didPaint = { dc in
        if testedAt == nil { evidence = paintedEvidence(fixture, in: dc, native: native) }
    }
    native.didTick = {
        guard let handle = native.handle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard testIsForeground(handle) != 0, testWindowIsVisibleOnPrimary(handle) != 0 else {
            shownSince = nil
            if testedAt != nil || now - startup > 12 {
                finish(false, "FAIL InfoBar window must be maximized, foreground, and on the primary monitor")
            }
            return
        }
        if let testedAt {
            if now - testedAt >= 3 {
                details.append("PASS translated InfoBar interaction finished")
                finish(true, "PASS framework integration finished")
            }
            return
        }
        if shownSince == nil { shownSince = now }
        guard let shownSince, now - shownSince >= 3 else { return }
        guard let evidence, evidence.passed else {
            finish(false, "FAIL native InfoBar GDI pixels (\(evidence?.detail ?? "no paint observed"))")
            return
        }

        details.append("PASS maximized, foreground, primary monitor")
        details.append("PASS native InfoBar GDI pixels (\(evidence.detail))")
        do {
            let completed = try fixture.verify { isDown, point in
                let x = Int32((point.x * native.scale).rounded())
                let y = Int32(((native.size.height - point.y) * native.scale).rounded())
                _ = testShowPointer(handle, x, y)
                testSendInput(handle, isDown ? TestDown : TestUp, x, y)
            }
            details.append("PASS original InfoBarStrip pointer actions — \(completed.joined(separator: ", "))")
            details.append("PASS outside release and cancelled capture did not activate")
        } catch {
            finish(false, "FAIL InfoBar actions: \(error.localizedDescription)")
            return
        }
        testedAt = ProcessInfo.processInfo.systemUptime
        fixture.checks.showCompletion()
        fixture.place(size: native.size)
        native.invalidate()
    }
    guard native.open(title: "Cra original InfoBar pointer actions", maximized: true) else { return false }
    native.setTimer(milliseconds: 250)
    return PlatformWindow.run() == 0 && succeeded
}

let arguments = CommandLine.arguments
let receipt = arguments.firstIndex(of: "--result").flatMap { index in
    arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1]) : nil
}
if arguments.contains("--result") && receipt == nil { exit(1) }
exit(runWindows(result: receipt) ? 0 : 1)
#else
do {
    let fixture = InfoBarFixture()
    fixture.window.updatePlatformState(isVisible: true, isKeyWindow: true)
    let completed = try fixture.verify { down, point in
        fixture.window.dispatchPointer(down ? .leftMouseDown : .leftMouseUp, at: point)
    }
    print("PASS original InfoBarStrip pointer actions — \(completed.joined(separator: ", "))")
}
#endif
