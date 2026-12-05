import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct StartupContent: View {
    let finished: Bool
    let updateValue: Double?

    var body: some View {
        VStack {
            ZStack(alignment: .topLeading) {
                Color.white.frame(width: ImportMetrics.columnWidth, height: 144).allowsHitTesting(false)
                ImportProgressHeader(sourceName: "Arc", finished: finished, hasFailures: false, c: ImportColors(dark: false))
            }
            UpdaterProgress(value: updateValue, label: updateValue == nil ? "Preparing update…" : "30 MB of 100 MB")
        }
    }
}

@MainActor
private final class ProgressChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 40, y: 50, width: 490, height: 320),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let host = NSHostingView(rootView: StartupContent(finished: false, updateValue: 0.3))
    private var evidence: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra import and updater progress"
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white
        window.makeKeyAndOrderFront(nil)
        later {
            guard let hwnd = self.foreground() else { return self.fail("original progress content owns the foreground") }
            let scale = self.window.backingScaleFactor
            guard SetWindowPos(hwnd, nil, 32, 48, Int32(515 * scale), Int32(340 * scale), UINT(SWP_NOACTIVATE | SWP_NOZORDER))
            else { return self.fail("original progress content is visible on primary") }
            self.window.contentView = self.host
            self.later { self.testImportAndDownload() }
        }
    }

    private func testImportAndDownload() {
        guard let hwnd = foreground(), let spinner = progressViews().first(where: { $0.bounds.width < 30 }),
              let bar = progressViews().first(where: { $0.bounds.width > 30 }),
              let ring = pixels(spinner, hwnd: hwnd) else { return fail("both original status indicators render") }
        expect(text("Importing from Arc") != nil && text("Hold on while we fetch your data") != nil &&
               abs(spinner.bounds.width - 16) < 0.1 && abs(spinner.bounds.height - 16) < 0.1,
               "original import shows the small spinner and its status")
        let filled = pixel(bar, dx: 0.15, dy: 0.5, hwnd: hwnd)
        let track = pixel(bar, dx: 0.70, dy: 0.5, hwnd: hwnd)
        expect(abs(bar.bounds.width - 170) < 0.1 && abs(bar.bounds.height - 4) < 0.1 &&
               bar.accessibilityValue() as? String == "30%" && filled != nil && track != nil && filled != track,
               "original download draws the exact 30 percent value and remaining track")
        later {
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let nextRing = self.pixels(spinner, hwnd: hwnd)
            self.expect(nextRing != nil && (reduceMotion ? nextRing == ring : nextRing != ring),
                        "spinner follows the Windows motion preference")
            self.host.rootView = StartupContent(finished: true, updateValue: nil)
            self.later {
                guard let marquee = self.progressViews().only,
                      let pattern = self.pixels(marquee, hwnd: hwnd) else {
                    return self.fail("completion hides the import spinner and mounts an update marquee")
                }
                self.expect(self.text("Imported from Arc") != nil && self.text("Everything is in place.") != nil &&
                            self.text("Preparing update…") != nil && spinner.window == nil &&
                            marquee.accessibilityValue() == nil && marquee.bounds.width > 100,
                            "completion unmounts the original spinner and update preparation uses an indeterminate track")
                self.later {
                    let next = self.pixels(marquee, hwnd: hwnd)
                    self.expect(next != nil && (reduceMotion ? next == pattern : next != pattern),
                                "the original update preparation visibly progresses without fabricating a percentage")
                    self.finish()
                }
            }
        }
    }

    private func foreground() -> HWND? {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), IsWindowVisible(hwnd) else { return nil }
        return hwnd
    }

    private func pixels(_ view: NSView, hwnd: HWND) -> [COLORREF]? {
        let data = (1...9).flatMap { y in (1...9).map { x in pixel(view, dx: Double(x) / 10, dy: Double(y) / 10, hwnd: hwnd) } }
        let available = data.compactMap { $0 }
        return data.count == available.count && Set(available).count > 1 ? available : nil
    }

    private func pixel(_ view: NSView, dx: Double, dy: Double, hwnd: HWND) -> COLORREF? {
        guard foreground() == hwnd, view.window === window, !view.visibleRect.isEmpty, let dc = GetDC(hwnd) else { return nil }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = view.convert(NSPoint(x: view.bounds.width * dx, y: view.bounds.height * dy), to: nil)
        let scale = window.backingScaleFactor
        let x = Int32((point.x * scale).rounded())
        let y = Int32(((window.frame.height - point.y) * scale).rounded())
        let value = GetPixel(dc, x, y)
        return value == COLORREF(0xffffffff) ? nil : value
    }

    private func progressViews() -> [NSView] { descendants(host).filter { $0.accessibilityRole() == .progressIndicator } }

    private func text(_ value: String) -> NSTextField? {
        descendants(host).compactMap { $0 as? NSTextField }.first { $0.stringValue == value }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }

    private func later(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(270), execute: work)
    }

    private func expect(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }
    private func fail(_ label: String) { expect(false, label); finish() }

    private func finish() {
        let passed = evidence.count == 5 && evidence.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { evidence.append("PASS framework integration finished") }
        let output = evidence.joined(separator: "\n") + "\n"
        print(output)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? output.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

MainActor.assumeIsolated {
    let test = ProgressChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
