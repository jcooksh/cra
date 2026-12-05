import AppKit
import Foundation
import WinSDK

@MainActor
private final class RoundTripDesktop: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 500, height: 350),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let preview = NSImageView(frame: NSRect(x: 120, y: 100, width: 192, height: 128))

    func applicationDidFinishLaunching(_ notification: Notification) {
        let result = ImageRoundTripChecks.exercise()
        window.title = "Cra Core Graphics image round-trip"
        window.backgroundColor = .white
        preview.image = result.displayed
        preview.imageScaling = .scaleAxesIndependently
        window.contentView?.addSubview(preview)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            var lines = result.checks
            let samples = self.visiblePixels()
            let visible = samples.count == 4 && ImageRoundTripChecks.isNear(samples[0], [255, 0, 0]) &&
                ImageRoundTripChecks.isNear(samples[1], [128, 128, 127]) &&
                ImageRoundTripChecks.isNear(samples[2], [188, 255, 188]) &&
                samples[3] == [255, 255, 255]
            lines.append((visible ? "PASS " : "FAIL ") + "the native image view displays the opaque, composited, and clear regions \(samples)")
            let passed = result.passed && visible
            if passed { lines.append("PASS framework integration finished") }
            let text = lines.joined(separator: "\n") + "\n"
            print(text)
            if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
                try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
            }
            self.window.close()
            exit(passed ? 0 : 1)
        }
    }

    private func visiblePixels() -> [[Int]] {
        guard let host = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              host == GetForegroundWindow(), let dc = GetDC(host) else { return [] }
        defer { _ = ReleaseDC(host, dc) }
        let frame = preview.convert(preview.bounds, to: nil)
        let scale = window.backingScaleFactor
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let column = Int32(((frame.minX + frame.width * x) * scale).rounded())
            let row = Int32(((window.frame.height - frame.maxY + frame.height * y) * scale).rounded())
            let value = GetPixel(dc, column, row)
            return [Int(value & 255), Int((value >> 8) & 255), Int((value >> 16) & 255)]
        }
        return [pixel(0.23, 0.25), pixel(0.29, 0.72), pixel(0.76, 0.25), pixel(0.76, 0.75)]
    }
}

MainActor.assumeIsolated {
    let test = RoundTripDesktop()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
