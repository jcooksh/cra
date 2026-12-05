import AppKit
import CraCore
import Dispatch
import Foundation
import WinSDK

private final class FlippedPaletteHost: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class LayerProof: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let palette = FlippedPaletteHost(frame: NSRect(x: 60, y: 140, width: 300, height: 120))
    private let outline = CAShapeLayer()
    private let mask = CAShapeLayer()
    private var results: [String] = []
    private var shadow: WindowsWindowShadow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let content = window.contentView else { finish(); return }
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.white.cgColor
        palette.wantsLayer = true
        let fill = NSView(frame: palette.bounds)
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor(red: 0.16, green: 0.48, blue: 0.82, alpha: 1).cgColor
        palette.addSubview(fill)
        let path = CommandBarPanelShape.path(palette.bounds, top: 10, bottom: 12)
        mask.frame = palette.bounds
        mask.path = path
        palette.layer?.mask = mask
        outline.frame = palette.bounds
        outline.path = path
        outline.fillColor = nil
        outline.strokeColor = NSColor(red: 0.85, green: 0.12, blue: 0.20, alpha: 1).cgColor
        outline.lineWidth = 5
        outline.zPosition = 10
        palette.layer?.addSublayer(outline)
        content.addSubview(palette)
        check(PlatformWindow(window: window).open(title: "Original Cra command palette layer rendering", maximized: true),
              "open maximized palette layer host")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700)) { self.exercise() }
    }

    private func exercise() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd) else {
            check(false, "verify native paint on primary desktop")
            finish()
            return
        }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { finish(); return }
        let corner = pixel(NSPoint(x: 1, y: 1), in: dc)
        let center = pixel(NSPoint(x: 70, y: 30), in: dc)
        let border = pixel(NSPoint(x: 75, y: 1), in: dc)
        _ = ReleaseDC(hwnd, dc)
        check(corner == 0x00ffffff && blue(center) > red(center), "original uneven shape clips native child fill at its corner")
        check(red(border) > blue(border) + 70, "original positive-z border strokes above the native child")
        outline.strokeColor = NSColor(red: 0.1, green: 0.85, blue: 0.2, alpha: 1).cgColor
        _ = UpdateWindow(hwnd)
        if let next = GetDC(hwnd) {
            let updated = pixel(NSPoint(x: 75, y: 1), in: next)
            check(green(updated) > red(updated) + 70 && green(updated) > blue(updated) + 70,
                  "changed sublayer redraws the native owner")
            _ = ReleaseDC(hwnd, next)
        }
        checkShadow()
    }

    private func checkShadow() {
        let panel = NSPanel(contentRect: NSRect(x: window.frame.midX - 150, y: window.frame.midY - 60, width: 300, height: 120),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        let shape = CAShapeLayer()
        if let content = panel.contentView {
            content.wantsLayer = true
            shape.frame = content.bounds
            shape.path = CommandBarPanelShape.path(content.bounds, top: 12, bottom: 12)
            content.layer?.mask = shape
        }
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        shadow = WindowsWindowShadow(owner: panel, margin: CGFloat(CommandBarShadow.margin), cornerRadius: 12,
                                     radius: CGFloat(CommandBarShadow.sigma), drop: CGFloat(CommandBarShadow.drop),
                                     opacity: CGFloat(CommandBarShadow.opacity))
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { self.sampleShadow(panel) }
    }

    private func sampleShadow(_ panel: NSPanel) {
        guard let handle = panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              let owner = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              let dc = GetDC(nil) else {
            check(false, "create the original palette's nonactivating drop shadow")
            finish()
            return
        }
        var bounds = RECT()
        let located = GetWindowRect(handle, &bounds)
        let center = (bounds.left + bounds.right) / 2
        let offset = Int32((12 * panel.backingScaleFactor).rounded())
        let above = GetPixel(dc, center, bounds.top - offset)
        let below = GetPixel(dc, center, bounds.bottom + offset)
        _ = ReleaseDC(nil, dc)
        if let region = CreateRectRgn(0, 0, 0, 0) {
            check(GetWindowRgn(handle, region) != ERROR && !PtInRegion(region, 1, 1) && PtInRegion(region, 35, 35),
                  "borderless palette applies its rounded shape to the actual HWND")
            _ = DeleteObject(region)
        }
        check(located && shadow?.isVisible == true && shadow?.isBehindOwner == true && GetForegroundWindow() == owner,
              "original drop shadow sits behind the pane without taking foreground focus")
        check(red(above) < 250 && red(below) + 10 < red(above) && red(below) > 120,
              "native per-pixel shadow darkens the underlying window and drops farther below the bar")
        panel.orderOut(nil)
        check(shadow?.isVisible == false, "native shadow follows the hidden palette")
        shadow?.close()
        panel.close()
        finish()
    }

    private func pixel(_ point: NSPoint, in dc: HDC) -> COLORREF {
        let p = palette.convert(point, to: nil)
        let scale = window.backingScaleFactor
        return GetPixel(dc, Int32((p.x * scale).rounded()), Int32(((window.frame.height - p.y) * scale).rounded()))
    }

    private func red(_ color: COLORREF) -> UInt32 { color & 255 }
    private func green(_ color: COLORREF) -> UInt32 { (color >> 8) & 255 }
    private func blue(_ color: COLORREF) -> UInt32 { (color >> 16) & 255 }

    private func check(_ value: Bool, _ label: String) { results.append((value ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 8 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = LayerProof()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
