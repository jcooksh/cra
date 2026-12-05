import AppKit

/// SwiftUI's `.background(.regularMaterial, in: RoundedRectangle(cornerRadius:))` with the
/// hairline `.strokeBorder(Color.primary.opacity(0.1))` most of Cra's floating bits wear.
final class MaterialCardView: NSVisualEffectView {
    init(radius: CGFloat, material: NSVisualEffectView.Material = .popover, border: Bool = true) {
        super.init(frame: .zero)
        self.material = material
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = border ? 1 : 0
        #if os(Windows)
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    override func updateLayer() {
        super.updateLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        }
    }
    #endif
}
