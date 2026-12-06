import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct SettingsEffectsFixture: View {
    private let red = Color(red: 1, green: 0, blue: 0)

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 20) {
                ZStack {
                    Color.clear.frame(width: 88, height: 56)
                    ArtAgentFace(size: 56)
                }
                SettingsArt.tabSize(.arc)
                SettingsArt.translucentSidebar
            }
            HStack(spacing: 20) {
                ZStack(alignment: .topLeading) {
                    red.frame(width: 36, height: 22).position(x: 20, y: 12)
                }.frame(width: 88, height: 56)

                ZStack {
                    red.frame(width: 52, height: 30).offset(x: 20)
                }
                .frame(width: 52, height: 38)
                .clipped()
                .frame(width: 88, height: 56)

                red.frame(width: 40, height: 32).blur(radius: 3).frame(width: 88, height: 56)
            }
        }
    }
}

@MainActor
private final class SettingsEffectsChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 330),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Settings illustration effects"
        window.backgroundColor = .white
        window.contentView = NSHostingView(rootView: SettingsEffectsFixture())
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700)) { self.verify() }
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

        let eyes = [sample(-114, -36), sample(-98, -36), sample(-106, -36)]
        let originalClip = [sample(-19, -40), sample(-19, -12)]
        let originalBlur = [sample(69, -64), sample(69, -56), sample(73, -44)]
        let position = [sample(-132, 22), sample(-108, 38)]
        let clipping = [sample(24, 38), sample(29, 38)]
        let blur = [sample(108, 38), sample(127, 38), sample(130, 38), sample(143, 38)]
        var evidence: [String] = []
        func check(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }

        check(eyes[0].isWhite && eyes[1].isWhite && eyes[2].red < 100,
              "the original agent face places both eyes around its top-origin anchor \(eyes); white samples \((-125...(-83)).filter { sample(CGFloat($0), -36).isWhite })")
        check(originalClip[0].green < 225 && originalClip[1].green >= 230,
              "the original tab-size Settings artwork clips the bottom of the sidebar \(originalClip)")
        check(originalBlur[0].red > originalBlur[1].red && originalBlur[1].red < 235 && originalBlur[1].blue > 200,
              "the original translucent sidebar shows the soft blue backdrop \(originalBlur)")
        check(position[0].isRed && position[1].isWhite, "an absolute position centers its child at the requested point \(position)")
        check(clipping[0].isRed && clipping[1].isWhite, "clipping cuts off overflowing drawing \(clipping)")
        check(blur[0].isRed && (40...180).contains(blur[1].green) &&
              blur[2].green > blur[1].green && blur[2].green < 250 && blur[3].isWhite,
              "Gaussian blur fades outward and preserves the source color \(blur)")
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

    var isRed: Bool { red > 245 && green < 10 && blue < 10 }
    var isWhite: Bool { red > 245 && green > 245 && blue > 245 }
    var description: String { "(\(red), \(green), \(blue))" }
}

MainActor.assumeIsolated {
    let test = SettingsEffectsChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
