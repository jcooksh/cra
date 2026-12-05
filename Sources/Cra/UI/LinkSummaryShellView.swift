import AppKit

/// The card's holder: its shadow follows its size.
final class LinkSummaryShellView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.3
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -4)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // CGPath(roundedRect:) traps on corners larger than half the rect.
        let r = NSRect(origin: .zero, size: newSize)
        let radius = LinkSummaryCardLayout.cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.shadowPath = r.width > 0 && r.height > 0
            ? CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2), cornerHeight: min(radius, r.height / 2), transform: nil)
            : nil
        CATransaction.commit()
    }
}
