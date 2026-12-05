import AppKit
import SwiftUI

@MainActor
private final class AppearanceRecorder: NSView {
    var changes: [NSAppearance.Name] = []

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changes.append(effectiveAppearance.name)
    }
}

@MainActor
func checkViewAppearance(in window: NSWindow) -> [(Bool, String)] {
    let app = NSApplication.shared
    let previous = app.appearance
    let previousWindowAppearance = window.appearance
    defer { window.appearance = previousWindowAppearance; app.appearance = previous }
    let light = NSAppearance(named: .aqua)!
    let dark = NSAppearance(named: .darkAqua)!
    app.appearance = light
    let root = AppearanceRecorder(frame: NSRect(x: 0, y: 0, width: 160, height: 120))
    let child = AppearanceRecorder(frame: root.bounds)
    let fixed = AppearanceRecorder(frame: root.bounds)
    fixed.appearance = light
    root.addSubview(child)
    root.addSubview(fixed)
    window.contentView?.addSubview(root)
    defer { root.removeFromSuperview() }
    let views = [root, child, fixed]

    func seen(_ root: [NSAppearance.Name], _ child: [NSAppearance.Name], _ fixed: [NSAppearance.Name],
              _ body: () -> Void) -> Bool {
        for view in views { view.changes.removeAll() }
        body()
        #if os(macOS)
        window.displayIfNeeded()
        #endif
        return views.map(\.changes) == [root, child, fixed]
    }

    let windowChange = seen([.darkAqua], [.darkAqua], []) { window.appearance = dark }
    let masked = seen([], [], []) { app.appearance = dark }
    let inherits = seen([], [], []) { window.appearance = nil }
    let appChange = seen([.aqua], [.aqua], []) { app.appearance = light }
    let reparent = AppearanceRecorder(frame: root.bounds)
    reparent.appearance = dark
    let moved = seen([], [.darkAqua], []) { reparent.addSubview(child) }
    let explicit = seen([], [.aqua], []) { child.appearance = light }
    let color = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.9, green: 0.6, blue: 0.2, alpha: 0.7)
            : NSColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 0.4)
    }
    let faded = NSColor(Color(nsColor: color).opacity(0.5))
    let replaced = color.withAlphaComponent(0.8)
    func matches(_ color: NSColor, red: CGFloat, alpha: CGFloat) -> Bool {
        guard let value = color.usingColorSpace(.sRGB) else { return false }
        return abs(value.redComponent - red) < 0.002 && abs(value.alphaComponent - alpha) < 0.002
    }
    var lightMatches = false, darkMatches = false, restored = false
    light.performAsCurrentDrawingAppearance {
        lightMatches = matches(color, red: 0.1, alpha: 0.4) && matches(faded, red: 0.1, alpha: 0.2)
        dark.performAsCurrentDrawingAppearance {
            darkMatches = matches(color, red: 0.9, alpha: 0.7) && matches(faded, red: 0.9, alpha: 0.35)
                && matches(replaced, red: 0.9, alpha: 0.8)
        }
        restored = NSAppearance.currentDrawing().name == .aqua && matches(color, red: 0.1, alpha: 0.4)
    }
    return [
        (lightMatches && darkMatches && restored, "retained AppKit and SwiftUI colors resolve against nested drawing appearances and preserve opacity"),
        (windowChange && fixed.effectiveAppearance.name == .aqua, "window appearance reaches original view overrides and respects local overrides"),
        (masked && inherits, "unchanged effective appearances suppress duplicate view callbacks"),
        (appChange, "application appearance updates an inheriting window and its child views"),
        (moved && explicit && child.effectiveAppearance.name == .aqua, "reparenting and explicit view appearance update the affected subtree"),
    ]
}
