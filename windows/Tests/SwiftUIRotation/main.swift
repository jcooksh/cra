import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct RotationFixture: View {
    let action: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            AgentsBanner().frame(width: 700)
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: 140, height: 95)
                Button(action: action) {
                    ZStack(alignment: .topLeading) {
                        Color(red: 1, green: 0, blue: 0)
                        Color(red: 0, green: 0, blue: 1).frame(width: 8, height: 8).position(x: 8, y: 7)
                        Text("L").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).position(x: 29, y: 10)
                    }.frame(width: 54, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rotated control")
                .rotationEffect(.degrees(90), anchor: .topLeading)
                .offset(x: 55, y: 15)
            }.frame(width: 140, height: 95)
        }
    }
}

@MainActor
private final class RotationChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 420),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private var clicks = 0
    private var evidence: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Settings Agents rotation"
        window.backgroundColor = .white
        window.contentView = NSHostingView(rootView: RotationFixture { [weak self] in self?.clicks += 1 })
        window.makeKeyAndOrderFront(nil)
        later { self.verify() }
    }

    private func verify() {
        guard let handle = window.nativeWindowHandle, let bounds = window.contentView?.bounds else {
            return fail("the original Agents banner mounted on Windows")
        }
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        guard GetForegroundWindow() == hwnd, let dc = GetDC(hwnd) else {
            return fail("the test owns the foreground client area")
        }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        func point(_ x: CGFloat, _ y: CGFloat) -> POINT {
            POINT(x: Int32(((bounds.midX + x) * scale).rounded()), y: Int32(((bounds.midY + y) * scale).rounded()))
        }
        func sample(_ x: CGFloat, _ y: CGFloat) -> Pixel {
            let p = point(x, y)
            return Pixel(GetPixel(dc, p.x, p.y))
        }

        let bitmap = [sample(-22, 48), sample(-26, 75), sample(12, 49)]
        let nativeTextDrawn = (-30 ... -19).contains { x in
            (65 ... 73).contains { sample(CGFloat(x), CGFloat($0)).white }
        }
        let original = [sample(-300, -71), sample(-270, -71)]
        expect(bitmap[0].blue && bitmap[1].red && bitmap[2].white,
               "a positive rotation turns clockwise about the top-leading corner \(bitmap)")
        expect(nativeTextDrawn, "native text remains visible inside the rotated control")
        expect(original[0].dark && original[1].purple,
               "the original Agents banner paints the positioned agent artwork \(original)")

        let view = NSHostingView(rootView: Rectangle().frame(width: 54, height: 20).rotationEffect(.degrees(90)))
        expect(abs(view.fittingSize.width - 54) < 0.1 && abs(view.fittingSize.height - 20) < 0.1,
               "rotation keeps the view’s SwiftUI layout size")

        guard click(point(12, 49), in: hwnd) else { return fail("pointer reached the original unrotated footprint") }
        later {
            self.expect(self.clicks == 0, "the unrotated footprint no longer receives a click")
            guard self.click(point(-26, 75), in: hwnd) else { return self.fail("pointer reached the rotated footprint") }
            self.later {
                self.expect(self.clicks == 1, "a real pointer click in the rotated footprint invokes the original SwiftUI action")
                self.finish()
            }
        }
    }

    private func click(_ client: POINT, in hwnd: HWND) -> Bool {
        var screen = client
        guard ClientToScreen(hwnd, &screen), SetCursorPos(screen.x, screen.y) else { return false }
        var input = [DWORD(MOUSEEVENTF_LEFTDOWN), DWORD(MOUSEEVENTF_LEFTUP)].map { flags in
            var action = INPUT()
            action.type = DWORD(INPUT_MOUSE)
            action.mi.dwFlags = flags
            return action
        }
        return SendInput(UINT(input.count), &input, Int32(MemoryLayout<INPUT>.size)) == UINT(input.count)
    }

    private func later(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: action)
    }

    private func expect(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }

    private func fail(_ label: String) {
        expect(false, label)
        finish()
    }

    private func finish() {
        let passed = evidence.count == 6 && evidence.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { evidence.append("PASS framework integration finished") }
        let output = evidence.joined(separator: "\n") + "\n"
        print(output)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? output.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

private struct Pixel: CustomStringConvertible {
    let r: Int
    let g: Int
    let b: Int

    init(_ value: UInt32) {
        r = Int(value & 255)
        g = Int(value >> 8 & 255)
        b = Int(value >> 16 & 255)
    }

    var blue: Bool { b > 220 && r < 45 && g < 45 }
    var red: Bool { r > 220 && g < 45 && b < 45 }
    var white: Bool { r > 245 && g > 245 && b > 245 }
    var purple: Bool { (70...125).contains(r) && (50...105).contains(g) && b > 175 }
    var dark: Bool { r < 70 && g < 70 && b < 70 }
    var description: String { "(\(r), \(g), \(b))" }
}

MainActor.assumeIsolated {
    let test = RotationChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
