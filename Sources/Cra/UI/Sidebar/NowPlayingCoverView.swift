import AppKit

/// The artwork, cropped to fill its 6 pt rounded square. Without artwork, the site's
/// icon on a plate of ink at 12 % (Yab's plate). A click goes back to the tab.
final class NowPlayingCoverView: NSView {
    var onClick: () -> Void = {}
    var placeholder = NSColor.white.withAlphaComponent(0.12) { didSet { refresh() } }
    var image: NSImage? { didSet { if image !== oldValue { refresh() } } }
    var fallback: NSImage? { didSet { if fallback !== oldValue { refresh() } } }
    private let iconLayer = CALayer()

    init(radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
        iconLayer.contentsGravity = .resizeAspect
        #if os(macOS)
        iconLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        #endif
        layer?.addSublayer(iconLayer)
        #if os(Windows)
        toolTip = "Back to Tab"
        #else
        _ = ArcTooltipAnchorView.attach(to: self, help: "Back to Tab")
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        layer?.backgroundColor = image == nil ? placeholder.cgColor : nil
        iconLayer.contents = image == nil ? fallback : nil
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let s = min(16, bounds.width * 0.6)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        iconLayer.frame = NSRect(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2, width: s, height: s)
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}
