import AppKit
import CraCore
import Foundation
import WinSDK
@_spi(WindowsDrawing) import CoreGraphics

@MainActor
private final class SymbolChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 540, height: 340),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let badge = NSImageView(frame: NSRect(x: 100, y: 112, width: 100, height: 100))
    private let emblem = NSImageView(frame: NSRect(x: 250, y: 112, width: 100, height: 100))
    private let configured = NSImageView(frame: NSRect(x: 400, y: 112, width: 100, height: 100))
    private let red = NSColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = NSColor(red: 0, green: 0, blue: 1, alpha: 1)
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let prototype = NSImage(systemSymbolName: "star.circle.fill", accessibilityDescription: "Favorites")
        let base = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        badge.image = prototype?.withSymbolConfiguration(base.applying(.init(paletteColors: [red, blue])))
        badge.imageScaling = .scaleAxesIndependently
        window.contentView?.addSubview(badge)

        let choice = FolderIconPick.system("arrow.down")
        emblem.image = choice.image
        emblem.contentTintColor = .black
        emblem.imageScaling = .scaleAxesIndependently
        window.contentView?.addSubview(emblem)

        configured.imageScaling = .scaleNone
        configured.symbolConfiguration = .init(pointSize: 44, weight: .bold)
        configured.image = prototype
        window.contentView?.addSubview(configured)
        check(configured.fittingSize == .init(width: 44, height: 44) && configured.image === prototype,
              "a view's symbol configuration changes fitting size without replacing its source image")
        configured.image = emblem.image
        let rasterSize = configured.fittingSize
        configured.image = prototype
        configured.symbolConfiguration = nil
        check(rasterSize == emblem.image?.size && configured.fittingSize == prototype?.size,
              "raster images keep their size and clearing configuration restores the original symbol size")
        configured.symbolConfiguration = .init(pointSize: 44, weight: .bold).applying(.init(paletteColors: [red, blue]))

        check(badge.image?.size == .init(width: 16, height: 16) &&
              badge.image?.accessibilityDescription == "Favorites" && prototype?.size.width == 12,
              "configuration composes the original Favorites badge size and description")
        var rasterRect = NSRect(x: 0, y: 0, width: 16, height: 16)
        let bitmap = badge.image?.cgImage(forProposedRect: &rasterRect, context: nil, hints: [.ctm: AffineTransform(scale: 2)])
        let redPixel = UInt32(0x0000ff)
        let bluePixel = UInt32(0xff0000)
        check(bitmap?.width == 32 && bitmap?.height == 32 && bitmapContains(bitmap, redPixel) && bitmapContains(bitmap, bluePixel),
              "2x rasterization retains separate star and disc colors")
        let blended = base.applying(.init(paletteColors: [red, blue])).applying(.init(hierarchicalColor: .white))
        let hierarchy = prototype?.withSymbolConfiguration(blended)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let layerAlphas = hierarchy?.windowsBGRA.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            (star: bytes[(8 * 16 + 8) * 4 + 3], disc: bytes[(8 * 16 + 2) * 4 + 3])
        }
        check(layerAlphas?.star == 255 && (149...156).contains(layerAlphas?.disc ?? 0) && !bitmapContains(hierarchy, redPixel),
              "the last configuration replaces the colors with hierarchical alpha layers (star \(layerAlphas?.star ?? 0), disc \(layerAlphas?.disc ?? 0))")
        check(emblem.image?.isTemplate == true && emblem.image?.size == .init(width: 16, height: 16) &&
              emblem.image === choice.image && bitmapContains(emblem.image?.cgImage(forProposedRect: nil, context: nil, hints: nil), 0) &&
              FolderIconPick.system("cra.missing.generated.proof").image == nil,
              "the original folder picker caches its rendered template and leaves unsupported symbols absent")

        var drawn = false
        let drawing = NSImage(size: .init(width: 12, height: 12), flipped: true) { rect in
            drawn = true
            self.red.setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: rect.width, height: 5)).fill()
            return true
        }
        let wasLazy = !drawn
        let pixels = drawing.cgImage(forProposedRect: nil, context: nil, hints: nil)?.windowsBGRA
        let topAlpha = (2 * 12 + 6) * 4 + 3
        let bottomAlpha = (9 * 12 + 6) * 4 + 3
        check(wasLazy && drawn && pixels?[topAlpha] == 255 && pixels?[bottomAlpha] == 0,
              "drawing-backed NSImage evaluates lazily and correctly maps flipped coordinates")

        _ = PlatformWindow(window: window).open(title: "Original Cra sidebar symbols", maximized: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            self.checkVisible()
            self.finish()
        }
    }

    private func bitmapContains(_ bitmap: CGImage?, _ color: UInt32) -> Bool {
        bitmap?.windowsBGRA.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            stride(from: 0, to: bytes.count, by: 4).contains { offset in
                bytes[offset + 3] == 255 &&
                    UInt32(bytes[offset]) << 16 | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) == color
            }
        } ?? false
    }

    private func checkVisible() {
        guard let host = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              host == GetForegroundWindow(), let dc = GetDC(host) else {
            check(false, "original sidebar artwork appears on the native desktop")
            return
        }
        defer { _ = ReleaseDC(host, dc) }
        let scale = window.backingScaleFactor
        func count(_ color: COLORREF, in view: NSView) -> Int {
            let frame = view.convert(view.bounds, to: nil)
            let top = Int32(((window.frame.height - frame.maxY) * scale).rounded())
            let x = Int32((frame.minX * scale).rounded())
            let endX = Int32((frame.maxX * scale).rounded())
            let endY = top + Int32((frame.height * scale).rounded())
            var hits = 0
            for row in stride(from: top, to: endY, by: 2) {
                for column in stride(from: x, to: endX, by: 2) where GetPixel(dc, column, row) == color { hits += 1 }
            }
            return hits
        }
        check(count(0x0000ff, in: badge) > 60 && count(0xff0000, in: badge) > 100 && count(0, in: emblem) > 40,
              "the original Favorites palette and folder template render on the actual native window")
        check(count(0x0000ff, in: configured) > 10 && count(0xff0000, in: configured) > 40,
              "applying the same palette to the view paints the differently sized symbol on screen")
    }

    private func check(_ passed: Bool, _ message: String) {
        results.append((passed ? "PASS " : "FAIL ") + message)
    }

    private func finish() {
        let passed = results.count == 9 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { results.append("PASS framework integration finished") }
        let text = results.joined(separator: "\n") + "\n"
        print(text)
        if let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count {
            try? text.write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
        }
        window.close()
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = SymbolChecks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
