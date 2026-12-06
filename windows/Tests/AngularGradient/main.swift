import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct GradientFixture: View {
    private let red = Color(red: 1, green: 0, blue: 0)
    private let green = Color(red: 0, green: 1, blue: 0)
    private let blue = Color(red: 0, green: 0, blue: 1)

    var body: some View {
        let full = AngularGradient(colors: [red, green, blue, .white, red], center: .center)
        VStack(spacing: 20) {
            SettingsArt.favoriteLogoOutline
            HStack(spacing: 16) {
                Rectangle().fill(full).frame(width: 72, height: 72)
                Circle().strokeBorder(full, lineWidth: 9).frame(width: 72, height: 72)
                AngularGradient(colors: [red, blue], center: .center, startAngle: .degrees(90), endAngle: .degrees(180))
                    .frame(width: 72, height: 72)
            }
        }
    }
}

@MainActor
private final class GradientChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 330),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Settings favorite logo outline"
        window.backgroundColor = .white
        window.contentView = NSHostingView(rootView: GradientFixture())
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) { self.verify() }
    }

    private func verify() {
        guard let handle = window.nativeWindowHandle, let bounds = window.contentView?.bounds else {
            return finish(["FAIL the original Settings artwork mounted on Windows"])
        }
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        guard GetForegroundWindow() == hwnd, let dc = GetDC(hwnd) else {
            return finish(["FAIL the test owns the foreground client area"])
        }
        defer { _ = ReleaseDC(hwnd, dc) }

        let scale = window.backingScaleFactor
        func sample(_ x: CGFloat, _ y: CGFloat) -> Pixel {
            Pixel(GetPixel(dc, Int32(((bounds.midX + x) * scale).rounded()), Int32(((bounds.midY + y) * scale).rounded())))
        }

        let fill = [sample(-64, 38), sample(-88, 62), sample(-112, 38)]
        let stroke = [sample(32, 38), sample(0, 70), sample(-32, 38)]
        let interior = sample(0, 38)
        let partial = [sample(112, 38), sample(88, 14)]
        var greenInOriginal = false
        var redInOriginal = false
        for y in -74...(-18) {
            for x in -44...44 {
                let color = sample(CGFloat(x), CGFloat(y))
                greenInOriginal = greenInOriginal || (color.green > 118 && color.green > color.red + 23 &&
                                                        color.green > color.blue + 10)
                redInOriginal = redInOriginal || (color.red > 182 && color.red > color.green + 68 &&
                                                    color.red > color.blue + 65)
            }
        }

        var evidence: [String] = []
        func check(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }
        check(fill[0].dominantRed && fill[1].dominantGreen && fill[2].dominantBlue,
              "full-turn shape fill uses clockwise angular stops \(fill)")
        check(stroke[0].dominantRed && stroke[1].dominantGreen && stroke[2].dominantBlue && interior.isWhite,
              "the gradient stays inside the stroked border \(stroke), interior \(interior)")
        check(partial[0].dominantRed && partial[1].dominantBlue,
              "partial sweep holds both endpoint colors on the uncovered arc \(partial)")
        check(greenInOriginal && redInOriginal, "the original Settings favorite outline renders its green and red gradient stops")
        finish(evidence)
    }

    private func finish(_ evidence: [String]) {
        let passed = evidence.allSatisfy { $0.hasPrefix("PASS ") }
        var lines = evidence
        if passed { lines.append("PASS framework integration finished") }
        let output = lines.joined(separator: "\n") + "\n"
        print(output)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? output.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

private struct Pixel: CustomStringConvertible {
    let red: Int
    let green: Int
    let blue: Int

    init(_ raw: UInt32) {
        red = Int(raw & 255)
        green = Int(raw >> 8 & 255)
        blue = Int(raw >> 16 & 255)
    }

    var dominantRed: Bool { red > 212 && green < 65 && blue < 65 }
    var dominantGreen: Bool { green > 212 && red < 65 && blue < 65 }
    var dominantBlue: Bool { blue > 212 && red < 65 && green < 65 }
    var isWhite: Bool { red > 245 && green > 245 && blue > 245 }
    var description: String { "(\(red), \(green), \(blue))" }
}

MainActor.assumeIsolated {
    let test = GradientChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
