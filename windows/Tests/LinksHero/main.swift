import AppKit
import Foundation
import SwiftUI
import WinSDK

@MainActor
private final class LinksArtworkChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let window = NSWindow(contentRect: .init(x: 120, y: 120, width: 780, height: 480),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private lazy var host = NSHostingView(rootView: LinksHero().frame(width: 684))
    private var results: [String] = []
    private var failures = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        app.appearance = NSAppearance(named: .aqua)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(red: 1, green: 1, blue: 1, alpha: 1).cgColor
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(650)) { self.verifyLight() }
    }

    private func expect(_ condition: Bool, _ detail: String) {
        if !condition { failures += 1 }
        results.append((condition ? "PASS " : "FAIL ") + detail)
    }

    private func descendants(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(descendants)
    }

    private func pixel(_ x: CGFloat, _ fromTop: CGFloat) -> (Int, Int, Int)? {
        guard let raw = window.nativeWindowHandle, let art = host.subviews.first else { return nil }
        let hwnd = raw.assumingMemoryBound(to: HWND__.self)
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return nil }
        defer { _ = ReleaseDC(hwnd, dc) }
        let rect = art.convert(art.bounds, to: nil)
        let scale = window.backingScaleFactor
        let color = GetPixel(dc, Int32(((rect.minX + x) * scale).rounded()),
                            Int32(((window.frame.height - rect.maxY + fromTop) * scale).rounded()))
        guard color != 0xffffffff else { return nil }
        return (Int(color & 255), Int((color >> 8) & 255), Int((color >> 16) & 255))
    }

    private func verifyLight() {
        let handle = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        expect(handle != nil && GetForegroundWindow() == handle, "original Links illustration is rendered on the foreground window")
        let light = pixel(20, 12)
        expect(host.subviews.first?.frame.size == NSSize(width: 684, height: 135) &&
               light.map { $0.0 >= 246 && (145...180).contains($0.1) && (145...180).contains($0.2) } == true,
               "original Links ZStack paints its full-size rose band")
        let outer = pixel(4, 133)
        let inner = pixel(12, 133)
        expect(outer.map { $0.1 > 240 } == true && inner.map { $0.1 < 190 } == true,
               "the original curved edge clips the rendered background at different points")
        let panel = pixel(80, 64)
        expect(panel.map { $0.1 > (light?.1 ?? 255) + 20 } == true &&
               descendants(host).compactMap { $0 as? NSImageView }.contains { $0.image?.systemSymbolName == "lock.fill" },
               "the translucent rounded panel and original address glyph draw above the band")
        app.appearance = NSAppearance(named: .darkAqua)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
            let dark = self.pixel(20, 12)
            self.expect(dark.map { (195...240).contains($0.0) && (104...145).contains($0.1) &&
                       (111...151).contains($0.2) } == true,
                        "existing Windows appearance notifications redraw the original dark palette")
            self.finish()
        }
    }

    private func finish() {
        window.close()
        if failures == 0 { results.append("PASS framework integration finished") }
        let receipt = results.joined(separator: "\n") + "\n"
        print(receipt)
        let arguments = CommandLine.arguments
        if let result = arguments.firstIndex(of: "--result"), result + 1 < arguments.count {
            do { try receipt.write(toFile: arguments[result + 1], atomically: true, encoding: .utf8) }
            catch {
                print(error)
                exit(2)
            }
        }
        exit(failures == 0 ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = LinksArtworkChecks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
