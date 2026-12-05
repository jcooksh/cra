import AppKit
import Dispatch
import Foundation
import SwiftUI
#if os(Windows)
import WinSDK
#endif

private struct GradientScreen: View {
    private let gradient = LinearGradient(
        stops: [.init(color: Color(red: 0, green: 0, blue: 1), location: 0),
                .init(color: .black, location: 0.25),
                .init(color: .white, location: 0.5),
                .init(color: Color(red: 1, green: 0, blue: 0), location: 1)],
        startPoint: UnitPoint(x: 0.1, y: 0.5),
        endPoint: UnitPoint(x: 0.9, y: 0.5))

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                NeighbourTile(icon: nil, dark: false)
                NeighbourTile(icon: nil, dark: true)
            }
            gradient.frame(width: 212, height: 48)
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [.white, Color(red: 1, green: 0, blue: 0)],
                                   startPoint: .center, endPoint: .center)
                        .frame(width: 12, height: 12)
                }
            Circle().fill(gradient).frame(width: 212, height: 80)
        }
        .frame(width: 212, height: 234)
        .background(Color.black)
    }
}

private struct RGB: Equatable, CustomStringConvertible {
    let red: Int
    let green: Int
    let blue: Int

    var description: String { "[\(red), \(green), \(blue)]" }
    var black: Bool { max(red, green, blue) <= 5 }
    var white: Bool { min(red, green, blue) >= 225 }
    var isRed: Bool { red >= 245 && max(green, blue) <= 8 }
    var isBlue: Bool { blue >= 245 && max(red, green) <= 8 }
}

private struct PixelChecks {
    func run(_ pixel: (Int, Int) -> RGB) -> [String] {
        var results: [String] = []
        func expect(_ value: Bool, _ label: String) { results.append((value ? "PASS " : "FAIL ") + label) }
        let a = pixel(42, 220)
        let b = pixel(42, 143)
        let c = pixel(150, 220)
        let d = pixel(150, 143)
        // Native macOS SwiftUI yields 143, 88, 52 and 30 on this opaque black surface.
        expect(abs(a.red - 143) < 5 && abs(b.red - 88) < 5 && abs(c.red - 52) < 5 && abs(d.red - 30) < 5,
               "Original onboarding light and dark tiles render distinct top-to-bottom alpha (\(a), \(b), \(c), \(d))")
        let corner = pixel(1, 232)
        let edge = pixel(5, 204)
        expect(corner.black && edge.red > 45, "Original onboarding gradient is clipped to its rounded shape (\(corner), \(edge))")

        let start = pixel(5, 104)
        let stop = pixel(63, 104)
        let middle = pixel(105, 104)
        let end = pixel(207, 104)
        expect(start.isBlue && max(stop.red, stop.green, stop.blue) < 10 && middle.white && end.isRed,
               "The direct gradient honors nonuniform stops and extends its endpoints (\(start), \(stop), \(middle), \(end))")

        let left = pixel(68, 40)
        let center = pixel(106, 40)
        let right = pixel(143, 40)
        let outside = pixel(50, 40)
        expect(left.isBlue && center.white && right.isRed && outside.black,
               "Gradient fill uses the circle bounds inside a wider frame (\(left), \(center), \(right), \(outside))")
        let solid = pixel(5, 122)
        expect(solid.isRed, "Coincident endpoints resolve to the last stop (\(solid))")
        return results
    }
}

#if os(Windows)
@MainActor
private final class Checks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: CGRect(x: 120, y: 100, width: 580, height: 420),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingView(rootView: GradientScreen())
        hosting.frame = CGRect(x: 40, y: 40, width: 212, height: 234)
        window.contentView?.addSubview(hosting)
        guard PlatformWindow(window: window).open(title: "Original Cra onboarding gradients", maximized: true) else {
            return finish([])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { self.check(hosting) }
    }

    private func check(_ view: NSView) {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish([]) }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return finish([]) }
        let scale = window.backingScaleFactor
        let results = PixelChecks().run { x, y in
            let point = view.convert(CGPoint(x: CGFloat(x), y: CGFloat(y)), to: nil)
            let rgb = GetPixel(dc, Int32((point.x * scale).rounded()),
                               Int32(((window.frame.height - point.y) * scale).rounded()) - 1)
            return RGB(red: Int(rgb & 255), green: Int((rgb >> 8) & 255), blue: Int((rgb >> 16) & 255))
        }
        _ = ReleaseDC(hwnd, dc)
        finish(results)
    }

    private func finish(_ results: [String]) {
        let success = results.count == 5 && results.allSatisfy { $0.hasPrefix("PASS ") }
        let report = results + (success ? ["PASS framework integration finished"] : [])
        try? (report.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: CommandLine.arguments.last!),
                                                           atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = Checks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
#else
MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: GradientScreen())
    renderer.scale = 1
    guard let image = renderer.cgImage else { exit(1) }
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = context.data!.assumingMemoryBound(to: UInt8.self)
    let results = PixelChecks().run { x, y in
        let offset = ((image.height - 1 - y) * image.width + x) * 4
        return RGB(red: Int(data[offset]), green: Int(data[offset + 1]), blue: Int(data[offset + 2]))
    }
    results.forEach { print($0) }
    exit(results.allSatisfy { $0.hasPrefix("PASS ") } ? 0 : 1)
}
#endif
