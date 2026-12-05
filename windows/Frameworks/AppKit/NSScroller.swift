import CoreGraphics
import Foundation

/// The scroll indicators use the same retained view hierarchy and pointer
/// capture as other AppKit controls, so they stay above their clip view.
open class NSScroller: NSControl {
    public enum Style { case legacy, overlay }
    public enum Part { case knobSlot, knob }

    public var scrollerStyle: Style = .overlay { didSet { if oldValue != scrollerStyle { needsDisplay = true } } }
    var isVertical = true
    var onScroll: ((CGFloat) -> Void)?
    private var position: CGFloat = 0
    private var proportion: CGFloat = 1
    private var grabbedAt: CGFloat?

    public var doubleValue: Double { Double(position) }
    public var knobProportion: CGFloat { proportion }
    open override var isFlipped: Bool { true }

    open class var isCompatibleWithOverlayScrollers: Bool { true }
    open class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: Style) -> CGFloat {
        scrollerStyle == .overlay ? 10 : 16
    }

    func update(value: CGFloat, proportion: CGFloat) {
        let next = max(0, min(1, value))
        let part = max(0, min(1, proportion))
        guard next != position || part != self.proportion else { return }
        position = next
        self.proportion = part
        needsDisplay = true
    }

    open func rect(for part: Part) -> NSRect {
        if part == .knobSlot { return bounds }
        let length = isVertical ? bounds.height : bounds.width
        guard length > 0 else { return .zero }
        let span = min(length, max(12, length * proportion))
        let leading = (length - span) * position
        if isVertical {
            return NSRect(x: bounds.minX, y: bounds.minY + leading, width: bounds.width, height: span)
        }
        return NSRect(x: bounds.minX + leading, y: bounds.minY, width: span, height: bounds.height)
    }

    @MainActor open func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        guard scrollerStyle == .legacy, let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor.labelColor.withAlphaComponent(0.06).cgColor)
        context.fill(slotRect)
    }

    @MainActor open func drawKnob() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let knob = rect(for: .knob).insetBy(dx: isVertical ? 3 : 1, dy: isVertical ? 1 : 3)
        guard !knob.isEmpty else { return }
        let radius = min(knob.width, knob.height) / 2
        context.setFillColor(NSColor.labelColor.withAlphaComponent(grabbedAt == nil ? 0.36 : 0.55).cgColor)
        context.addPath(CGPath(roundedRect: knob, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }

    @MainActor open override func draw(_ dirtyRect: NSRect) {
        guard proportion < 1 else { return }
        drawKnobSlot(in: bounds, highlight: grabbedAt != nil)
        drawKnob()
    }

    open override func hitTest(_ point: NSPoint) -> NSView? {
        guard proportion < 1 else { return nil }
        return super.hitTest(point)
    }

    open override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let knob = rect(for: .knob)
        let pointer = isVertical ? point.y - bounds.minY : point.x - bounds.minX
        let leading = isVertical ? knob.minY - bounds.minY : knob.minX - bounds.minX
        let length = isVertical ? knob.height : knob.width
        grabbedAt = knob.contains(point) ? pointer - leading : length / 2
        moveKnob(with: event)
        needsDisplay = true
    }

    open override func mouseDragged(with event: NSEvent) { moveKnob(with: event) }
    open override func mouseUp(with event: NSEvent) { cancelPointerTracking() }

    override func cancelPointerTracking() {
        grabbedAt = nil
        needsDisplay = true
    }

    private func moveKnob(with event: NSEvent) {
        guard let grabbedAt else { return }
        let knob = rect(for: .knob)
        let range = isVertical ? bounds.height - knob.height : bounds.width - knob.width
        guard range > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let pointer = isVertical ? point.y - bounds.minY : point.x - bounds.minX
        onScroll?(max(0, min(1, (pointer - grabbedAt) / range)))
    }
}
