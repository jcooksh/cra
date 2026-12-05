import AppKit

/// Arc's colours for Capture (ARC_Capture.bundle's asset catalog, dark appearance where it has one).
enum CaptureStyle {
    /// The ring around what is being captured (measured #161C2F).
    static let ring = NSColor(srgbRed: 22 / 255, green: 28 / 255, blue: 47 / 255, alpha: 1)
    /// Greyscale (Rec. 601 luma) under a 25 % black veil: 243 → 181, 255 → 191 (measured).
    static let dim: CGFloat = 0.75
    /// Arc's OverlayBubbleText, which reads at ~78 % on the white card (measured 93,55,169 at its darkest).
    static let bubbleText = NSColor(srgbRed: 0.204, green: 0.021, blue: 0.58, alpha: 0.78)
    static let bubbleBlue = NSColor(srgbRed: 0, green: 0.278, blue: 1, alpha: 0.5)
    static let bubblePink = NSColor(srgbRed: 1, green: 0.6, blue: 0.6, alpha: 0.5)
}

/// Arc's ContentCaptureOverlayBubble: a white 354 × 65 pt card 36.5 pt above the page's bottom,
/// centred, 17 pt corners, a hairline from pink to blue, 14 pt semibold purple text, in a soft
/// pink and blue glow. "Click or drag…" while there is an element to click, "Drag…" otherwise.
/// It fades in over ~0.16 s; the dimming itself is instant.
final class CaptureBubble: NSView {
    static let size = CGSize(width: 354, height: 65)
    static let bottomInset: CGFloat = 36.5
    static let cornerRadius: CGFloat = 17
    static let clickText = "Click or drag to capture a portion of this page"
    static let dragText = "Drag to capture a portion of this page"

    private let glowPink = CAGradientLayer()
    private let glowBlue = CAGradientLayer()
    private let card = CALayer()
    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let label = NSTextField(labelWithString: CaptureBubble.dragText)
    private var canClick = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        // Arc's glow darkens the dimmed page with a tint rather than lighting it (measured beside the
        // card: 163 grey → 155,147,148 on the left, 140,143,156 on the right, gone ~90 pt out).
        let pink = NSColor(srgbRed: 95 / 255, green: 45 / 255, blue: 50 / 255, alpha: 0.3)
        let blue = NSColor(srgbRed: 20 / 255, green: 35 / 255, blue: 120 / 255, alpha: 0.34)
        for (g, c) in [(glowPink, pink), (glowBlue, blue)] {
            g.type = .radial
            g.colors = [c.cgColor, c.withAlphaComponent(0).cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            layer?.addSublayer(g)
        }
        card.backgroundColor = NSColor.white.cgColor
        card.cornerRadius = Self.cornerRadius
        card.cornerCurve = .continuous
        layer?.addSublayer(card)
        rim.colors = [CaptureStyle.bubblePink.withAlphaComponent(0.35).cgColor, CaptureStyle.bubbleBlue.withAlphaComponent(0.35).cgColor]
        rim.startPoint = CGPoint(x: 0, y: 0.5)
        rim.endPoint = CGPoint(x: 1, y: 0.5)
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.black.cgColor
        rimMask.lineWidth = 1
        rim.mask = rimMask
        layer?.addSublayer(rim)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = CaptureStyle.bubbleText
        label.alignment = .center
        addSubview(label)
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        card.frame = bounds
        rim.frame = bounds
        rimMask.frame = bounds
        rimMask.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: Self.cornerRadius - 0.5, cornerHeight: Self.cornerRadius - 0.5, transform: nil)
        // The glow: pink low on the left, blue on the right, spilling well past the card.
        glowPink.frame = CGRect(x: -130, y: -70, width: 330, height: 205)
        glowBlue.frame = CGRect(x: bounds.width - 200, y: -80, width: 330, height: 225)
        CATransaction.commit()
        label.sizeToFit()
        label.frame = NSRect(x: 0, y: ((bounds.height - label.frame.height) / 2).rounded(), width: bounds.width, height: label.frame.height)
    }

    func appear() {
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.16
            c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func show(_ visible: Bool) {
        alphaValue = visible ? 1 : 0
    }

    func setCanClick(_ can: Bool) {
        guard can != canClick else { return }
        canClick = can
        label.stringValue = can ? Self.clickText : Self.dragText
    }
}
