import AppKit

/// Arc 1.171's list scroller (31 Oct 2026, issue #31): AppKit's overlay scroller, shown while
/// scrolling and faded out after, with no track and a 4 pt knob 3 pt in from the sidebar's
/// edge, white at 49 % on dark themes. It is only as wide as the 10 pt gutter right of the rows,
/// so it never covers a row's trailing buttons.
/// With "Show scroll bars: Always" (or Automatic with a mouse) Arc follows the system to a legacy
/// scroller instead (1 Nov 2026, issue #48): always shown, no track, AppKit's legacy knob (5 pt
/// wide, 3 pt in, 1 pt inside its knob rect, 50 % white or black), and its rows give up 8 pt.
/// Forcing overlay there hid the knob: AppKit never fades an overlay knob in while the system
/// prefers legacy. The legacy knob snaps to pixels, as the sidebar can be any width.
final class SidebarScroller: NSScroller {
    var isDarkTheme = true { didSet { if isDarkTheme != oldValue { needsDisplay = true } } }

    /// AppKit flashes an overlay knob as soon as two fingers touch the trackpad over a list, and
    /// a swipe between spaces starts like that: the window's scroll monitor hides the knob until
    /// a gesture turns out to scroll the list (the legacy scroller always shows).
    static var hiddenForSwipe = false {
        didSet {
            if hiddenForSwipe != oldValue {
                all.removeAll { $0.scroller == nil }
                for reference in all { reference.scroller?.needsDisplay = true }
            }
        }
    }

    private struct Reference { weak var scroller: SidebarScroller? }
    private static var all: [Reference] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        Self.all.removeAll { $0.scroller == nil }
        Self.all.append(Reference(scroller: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 10 }

    @MainActor override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    @MainActor override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.height > 0 else { return }
        if scrollerStyle == .legacy {
            let r = NSRect(x: bounds.maxX - 8, y: knob.minY + 1, width: 5, height: max(0, knob.height - 2))
            let color = NSColor(white: isDarkTheme ? 1 : 0, alpha: 0.5)
            #if os(Windows)
            let scale = window?.backingScaleFactor ?? 1
            func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
            let aligned = NSRect(x: snapped(r.minX), y: snapped(r.minY),
                                 width: snapped(r.maxX) - snapped(r.minX), height: snapped(r.maxY) - snapped(r.minY))
            fill(aligned, radius: 2.5, color: color)
            #else
            color.setFill()
            NSBezierPath(roundedRect: backingAlignedRect(r, options: .alignAllEdgesNearest), xRadius: 2.5, yRadius: 2.5).fill()
            #endif
            return
        }
        guard !Self.hiddenForSwipe else { return }
        let r = NSRect(x: bounds.maxX - 7, y: knob.minY + 2, width: 4, height: max(0, knob.height - 4))
        let color = isDarkTheme ? NSColor.white.withAlphaComponent(0.49) : NSColor.black.withAlphaComponent(0.3)
        #if os(Windows)
        fill(r, radius: 2, color: color)
        #else
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
        #endif
    }

    #if os(Windows)
    @MainActor private func fill(_ rect: NSRect, radius: CGFloat, color: NSColor) {
        guard !rect.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(color.cgColor)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
    #endif
}
