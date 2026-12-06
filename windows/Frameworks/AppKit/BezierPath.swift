import CoreGraphics
import Foundation

/// AppKit paths rendered by the same CoreGraphics context as hosted views.
public final class NSBezierPath {
    public enum WindingRule { case nonZero, evenOdd }
    public typealias LineCapStyle = CGLineCap
    public typealias LineJoinStyle = CGLineJoin

    private let path = CGMutablePath()
    public var bounds: NSRect { path.boundingBoxOfPath }
    public var lineWidth: CGFloat = 1
    public var lineCapStyle: LineCapStyle = .butt
    public var lineJoinStyle: LineJoinStyle = .miter
    public var windingRule: WindingRule = .nonZero
    private var lineDashPattern: [CGFloat] = []
    private var lineDashPhase: CGFloat = 0

    public func setLineDash(_ pattern: UnsafePointer<CGFloat>?, count: Int, phase: CGFloat) {
        if let pattern, count > 0 {
            lineDashPattern = Array(UnsafeBufferPointer(start: pattern, count: count))
        } else {
            lineDashPattern = []
        }
        lineDashPhase = phase
    }

    public init() {}

    public init(roundedRect rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) {
        path.addRoundedRect(in: rect, cornerWidth: xRadius, cornerHeight: yRadius)
    }

    public init(rect: NSRect) { path.addRect(rect) }
    public init(ovalIn rect: NSRect) { path.addEllipse(in: rect) }

    public func move(to point: NSPoint) { path.move(to: point) }
    public func line(to point: NSPoint) { path.addLine(to: point) }
    public func curve(to end: NSPoint, controlPoint1 first: NSPoint, controlPoint2 second: NSPoint) {
        path.addCurve(to: end, control1: first, control2: second)
    }
    public func appendArc(withCenter center: NSPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat,
                          clockwise: Bool = false) {
        path.addArc(center: center, radius: radius, startAngle: startAngle * (.pi / 180),
                    endAngle: endAngle * (.pi / 180), clockwise: clockwise)
    }
    public func close() { path.closeSubpath() }
    public func append(_ other: NSBezierPath) { path.addPath(other.path) }

    public func addClip() { NSGraphicsContext.current?.cgContext.clip(to: path, using: windingRule == .evenOdd ? .evenOdd : .winding) }
    public func fill() { NSGraphicsContext.current?.cgContext.draw(path, using: windingRule == .evenOdd ? .eoFill : .fill) }
    public func stroke() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineWidth(lineWidth)
        context.setLineCap(lineCapStyle)
        context.setLineJoin(lineJoinStyle)
        context.draw(path, using: .stroke)
    }
}

public extension CGRect {
    func fill() { NSGraphicsContext.current?.cgContext.fill(self) }

    func fill(using operation: NSCompositingOperation) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setBlendMode(operation == .clear ? .clear : .normal)
        cg.fill(self)
    }
}
