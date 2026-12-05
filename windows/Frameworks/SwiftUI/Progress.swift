import AppKit
import CoreGraphics
import Foundation

public enum ProgressViewStyle: Equatable {
    case automatic, linear, circular
}

public struct ProgressView: View {
    let fraction: Double?
    var style: ProgressViewStyle = .automatic

    public init() { fraction = nil }

    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1) {
        fraction = value.map { value in
            guard total.isFinite, total > 0, !value.isNaN else { return 0 }
            return Double(max(0, min(1, value / total)))
        }
    }

    public func progressViewStyle(_ style: ProgressViewStyle) -> ProgressView {
        var result = self
        result.style = style
        return result
    }

    public var body: Never { fatalError("ProgressView is rendered by its host") }
}

final class HostingProgressView: NSControl {
    private var fraction: Double?
    private var isLinear = false
    private var link: CADisplayLink?
    private var phase: CGFloat = 0
    private var lastFrame: TimeInterval = 0

    func update(_ progress: ProgressView, size: ControlSize) {
        let linear = progress.style == .linear || (progress.style == .automatic && progress.fraction != nil)
        guard fraction != progress.fraction || isLinear != linear || controlSize != size else { return }
        fraction = progress.fraction
        isLinear = linear
        controlSize = size
        if fraction != nil { MainActor.assumeIsolated { stopAnimation() } }
        needsDisplay = true
    }

    var fillsWidth: Bool { isLinear }

    override var fittingSize: NSSize {
        let diameter: CGFloat
        let height: CGFloat
        switch controlSize {
        case .mini: diameter = 10; height = 3
        case .small: diameter = 16; height = 4
        case .regular: diameter = 20; height = 6
        case .large: diameter = 28; height = 8
        }
        return isLinear ? NSSize(width: 96, height: height) : NSSize(width: diameter, height: diameter)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .progressIndicator }
    override func accessibilityLabel() -> String? { super.accessibilityLabel() ?? "Progress" }
    override func accessibilityValue() -> Any? {
        super.accessibilityValue() ?? fraction.map { "\(Int(($0 * 100).rounded()))%" }
    }

    @MainActor override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopAnimation() }
    }

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if fraction == nil && !reduceMotion && link == nil, window?.isVisible == true {
            let display = displayLink(target: self, selector: DisplayLinkSelector(HostingProgressView.self) { view, link in
                guard view.window?.isVisible == true, !view.visibleRect.isEmpty else {
                    view.stopAnimation()
                    return
                }
                // A progress glyph does not need to repaint the window at the monitor's full refresh rate.
                guard link.timestamp - view.lastFrame >= 1.0 / 30 else { return }
                view.lastFrame = link.timestamp
                view.phase = CGFloat(link.timestamp.truncatingRemainder(dividingBy: 1.1) / 1.1)
                view.needsDisplay = true
            })
            link = display
            display.add(to: .main, forMode: .common)
        } else if reduceMotion { stopAnimation() }
        let position = reduceMotion ? 0.25 : phase
        let ink = NSColor.labelColor
        if isLinear {
            let height = min(bounds.height, fittingSize.height)
            let track = CGRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
            fill(track, with: ink.withAlphaComponent(0.23), in: context)
            let amount = track.width * CGFloat(fraction ?? 0.28)
            let leading = fraction == nil ? track.minX + (track.width - amount) * (1 - abs(2 * position - 1)) : track.minX
            fill(CGRect(x: leading, y: track.minY, width: amount, height: height), with: ink, in: context)
        } else {
            let diameter = min(bounds.width, bounds.height, fittingSize.width)
            let width = max(1, diameter * 0.12)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = max(0, (diameter - width) / 2)
            let start = CGFloat.pi / 2
            context.setLineWidth(width)
            context.setLineCap(.round)
            stroke(center, radius: radius, from: start, turns: 1, with: ink.withAlphaComponent(0.23), in: context)
            let leading = fraction == nil ? start - 2 * .pi * position : start
            stroke(center, radius: radius, from: leading, turns: CGFloat(fraction ?? 0.25), with: ink, in: context)
        }
    }

    @MainActor private func stopAnimation() {
        link?.invalidate()
        link = nil
    }

    private func fill(_ rect: CGRect, with color: NSColor, in context: CGContext) {
        guard rect.width > 0, rect.height > 0 else { return }
        let path = CGMutablePath()
        let radius = min(rect.width, rect.height) / 2
        path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        context.addPath(path)
        context.setFillColor(color.cgColor)
        context.fillPath()
    }

    private func stroke(_ center: CGPoint, radius: CGFloat, from angle: CGFloat, turns: CGFloat,
                        with color: NSColor, in context: CGContext) {
        guard radius > 0, turns > 0 else { return }
        let path = CGMutablePath()
        if turns == 1 {
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        } else {
            path.addArc(center: center, radius: radius, startAngle: angle, endAngle: angle - turns * 2 * .pi, clockwise: true)
        }
        context.addPath(path)
        context.setStrokeColor(color.cgColor)
        context.strokePath()
    }
}
