import Foundation
#if os(macOS)
import CoreGraphics
#endif

public enum CGPathFillRule: Equatable, Sendable { case winding, evenOdd }

public class CGPath: @unchecked Sendable {
    public enum Element: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case quadCurve(control: CGPoint, to: CGPoint)
        case curve(control1: CGPoint, control2: CGPoint, to: CGPoint)
        case close

        fileprivate func applying(_ transform: CGAffineTransform) -> Element {
            switch self {
            case .move(let p): return .move(p.applying(transform))
            case .line(let p): return .line(p.applying(transform))
            case .quadCurve(let control, let end):
                return .quadCurve(control: control.applying(transform), to: end.applying(transform))
            case .curve(let first, let second, let end):
                return .curve(control1: first.applying(transform), control2: second.applying(transform),
                              to: end.applying(transform))
            case .close: return .close
            }
        }
    }

    private var storage: [Element]
    private let lock = NSLock()

    public var elements: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    public var isEmpty: Bool { elements.isEmpty }
    public var currentPoint: CGPoint { Self.currentPoint(in: elements) ?? .zero }

    fileprivate init(_ elements: [Element]) { storage = elements }

    public convenience init(rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) {
        self.init(Self.rectangle(rect), applying: transform)
    }

    public convenience init(roundedRect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat,
                            transform: UnsafePointer<CGAffineTransform>?) {
        self.init(Self.roundedRectangle(roundedRect, rx: cornerWidth, ry: cornerHeight), applying: transform)
    }

    public convenience init(ellipseIn rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) {
        self.init(Self.roundedRectangle(rect, rx: rect.width / 2, ry: rect.height / 2), applying: transform)
    }

    private convenience init(_ elements: [Element], applying transform: UnsafePointer<CGAffineTransform>?) {
        if let transform { self.init(elements.map { $0.applying(transform.pointee) }) }
        else { self.init(elements) }
    }

    public func copy() -> CGPath? { CGPath(elements) }
    public func copy(using transform: UnsafePointer<CGAffineTransform>?) -> CGPath? {
        CGPath(elements, applying: transform)
    }

    public func mutableCopy() -> CGMutablePath? { CGMutablePath(elements) }
    public func mutableCopy(using transform: UnsafePointer<CGAffineTransform>?) -> CGMutablePath? {
        let snapshot = elements
        return CGMutablePath(transform.map { t in snapshot.map { $0.applying(t.pointee) } } ?? snapshot)
    }

    fileprivate func edit(_ mutation: (inout [Element]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        mutation(&storage)
    }

    fileprivate static func currentPoint(in elements: [Element]) -> CGPoint? {
        var current: CGPoint?
        var start: CGPoint?
        for item in elements {
            switch item {
            case .move(let p): start = p; current = p
            case .line(let p), .quadCurve(_, let p), .curve(_, _, let p): current = p
            case .close: current = start
            }
        }
        return current
    }

    fileprivate static func rectangle(_ rect: CGRect) -> [Element] {
        guard !rect.isNull, !rect.isInfinite else { return [] }
        return [.move(CGPoint(x: rect.minX, y: rect.minY)), .line(CGPoint(x: rect.maxX, y: rect.minY)),
                .line(CGPoint(x: rect.maxX, y: rect.maxY)), .line(CGPoint(x: rect.minX, y: rect.maxY)), .close]
    }

    fileprivate static func roundedRectangle(_ rect: CGRect, rx: CGFloat, ry: CGFloat) -> [Element] {
        guard !rect.isNull, !rect.isInfinite else { return [] }
        let x = min(max(0, rx), rect.width / 2)
        let y = min(max(0, ry), rect.height / 2)
        guard x > 0, y > 0 else { return rectangle(rect) }
        let l = rect.minX, r = rect.maxX, b = rect.minY, t = rect.maxY
        let k: CGFloat = 0.5522847498307936
        return [
            .move(CGPoint(x: l + x, y: b)),
            .line(CGPoint(x: r - x, y: b)),
            .curve(control1: CGPoint(x: r - x + k * x, y: b),
                   control2: CGPoint(x: r, y: b + y - k * y), to: CGPoint(x: r, y: b + y)),
            .line(CGPoint(x: r, y: t - y)),
            .curve(control1: CGPoint(x: r, y: t - y + k * y),
                   control2: CGPoint(x: r - x + k * x, y: t), to: CGPoint(x: r - x, y: t)),
            .line(CGPoint(x: l + x, y: t)),
            .curve(control1: CGPoint(x: l + x - k * x, y: t),
                   control2: CGPoint(x: l, y: t - y + k * y), to: CGPoint(x: l, y: t - y)),
            .line(CGPoint(x: l, y: b + y)),
            .curve(control1: CGPoint(x: l, y: b + y - k * y),
                   control2: CGPoint(x: l + x - k * x, y: b), to: CGPoint(x: l + x, y: b)),
            .close
        ]
    }

    public var boundingBox: CGRect { bounds(includeControls: true) }
    public var boundingBoxOfPath: CGRect { bounds(includeControls: false) }

    private func bounds(includeControls: Bool) -> CGRect {
        var extent = PathExtent()
        var current: CGPoint?
        var start: CGPoint?
        for item in elements {
            switch item {
            case .move(let p):
                current = p
                start = p
                extent.include(p)
            case .line(let p):
                extent.include(p)
                current = p
            case .quadCurve(let control, let end):
                extent.include(end)
                if includeControls {
                    extent.include(control)
                } else if let current {
                    let parameters = PathCurves.quadraticExtremum(current.x, control.x, end.x)
                        + PathCurves.quadraticExtremum(current.y, control.y, end.y)
                    for t in parameters { extent.include(PathCurves.quad(current, control, end, t)) }
                }
                current = end
            case .curve(let c1, let c2, let end):
                extent.include(end)
                if includeControls {
                    extent.include(c1)
                    extent.include(c2)
                } else if let current {
                    let parameters = PathCurves.cubicExtrema(current.x, c1.x, c2.x, end.x)
                        + PathCurves.cubicExtrema(current.y, c1.y, c2.y, end.y)
                    for t in parameters { extent.include(PathCurves.cubic(current, c1, c2, end, t)) }
                }
                current = end
            case .close:
                current = start
            }
        }
        return extent.rect
    }

    public func contains(_ point: CGPoint, using rule: CGPathFillRule = .winding,
                         transform: CGAffineTransform = .identity) -> Bool {
        let point = point.applying(transform)
        guard point.x.isFinite, point.y.isFinite else { return false }
        let tolerance: CGFloat = 0.0001
        let flat = flattened(tolerance: tolerance)
        var crossings = 0
        var winding = 0
        for outline in flat where outline.count >= 2 {
            var previous = outline[outline.count - 1]
            for next in outline {
                defer { previous = next }
                if PathCurves.onSegment(point, previous, next, tolerance: tolerance) { return true }
                guard (previous.y > point.y) != (next.y > point.y) else { continue }
                let x = previous.x + (point.y - previous.y) * (next.x - previous.x) / (next.y - previous.y)
                if x > point.x {
                    crossings += 1
                    winding += next.y > previous.y ? 1 : -1
                }
            }
        }
        return rule == .evenOdd ? crossings % 2 != 0 : winding != 0
    }

    /// Piecewise-linear outlines for backends without native Bézier support.
    public func flattened(tolerance: CGFloat, transform: CGAffineTransform = .identity) -> [[CGPoint]] {
        flattenedSubpaths(tolerance: tolerance, transform: transform).map(\.points)
    }

    func flattenedSubpaths(tolerance: CGFloat, transform: CGAffineTransform = .identity) -> [FlattenedSubpath] {
        let tolerance = max(0.000_000_01, tolerance)
        var paths: [FlattenedSubpath] = []
        var outline: [CGPoint] = []
        var current: CGPoint?
        var start: CGPoint?
        for raw in elements {
            switch raw.applying(transform) {
            case .move(let p):
                if !outline.isEmpty { paths.append(FlattenedSubpath(points: outline, closed: false)) }
                outline = [p]
                start = p
                current = p
            case .line(let p):
                if outline.isEmpty, let current { outline.append(current) }
                outline.append(p)
                current = p
            case .quadCurve(let control, let end):
                if let current {
                    if outline.isEmpty { outline.append(current) }
                    PathCurves.flattenQuad(current, control, end, tolerance, remaining: 18, into: &outline)
                } else { outline.append(end) }
                current = end
            case .curve(let first, let second, let end):
                if let current {
                    if outline.isEmpty { outline.append(current) }
                    PathCurves.flattenCubic(current, first, second, end, tolerance, remaining: 18, into: &outline)
                } else { outline.append(end) }
                current = end
            case .close:
                if let start, !outline.isEmpty, outline.last != start { outline.append(start) }
                if !outline.isEmpty { paths.append(FlattenedSubpath(points: outline, closed: true)) }
                outline = []
                current = start
            }
        }
        if !outline.isEmpty { paths.append(FlattenedSubpath(points: outline, closed: false)) }
        return paths
    }
}

public final class CGMutablePath: CGPath, @unchecked Sendable {
    public convenience init() { self.init([]) }
    fileprivate override init(_ elements: [Element]) { super.init(elements) }

    public func move(to point: CGPoint, transform: CGAffineTransform = .identity) {
        appendShape([.move(point.applying(transform))])
    }

    public func addLine(to point: CGPoint, transform: CGAffineTransform = .identity) {
        append(.line(point.applying(transform)))
    }

    public func addLines(between points: [CGPoint], transform: CGAffineTransform = .identity) {
        guard let first = points.first else { return }
        edit { trail in
            trail.append(.move(first.applying(transform)))
            trail.append(contentsOf: points.dropFirst().map { .line($0.applying(transform)) })
        }
    }

    public func addQuadCurve(to end: CGPoint, control: CGPoint, transform: CGAffineTransform = .identity) {
        append(.quadCurve(control: control.applying(transform), to: end.applying(transform)))
    }

    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint,
                         transform: CGAffineTransform = .identity) {
        append(.curve(control1: control1.applying(transform), control2: control2.applying(transform),
                      to: end.applying(transform)))
    }

    private func append(_ element: Element) {
        edit { if !$0.isEmpty { $0.append(element) } }
    }

    private func appendShape(_ shape: [Element]) {
        guard !shape.isEmpty else { return }
        edit { trail in
            if case .move? = trail.last { trail.removeLast() }
            trail.append(contentsOf: shape)
        }
    }

    public func closeSubpath() {
        edit { if let last = $0.last, last != .close { $0.append(.close) } }
    }

    public func addPath(_ path: CGPath, transform: CGAffineTransform = .identity) {
        appendShape(path.elements.map { $0.applying(transform) })
    }

    public func addRect(_ rect: CGRect, transform: CGAffineTransform = .identity) {
        appendShape(Self.rectangle(rect).map { $0.applying(transform) })
    }

    public func addRoundedRect(in rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat,
                               transform: CGAffineTransform = .identity) {
        let shape = Self.roundedRectangle(rect, rx: cornerWidth, ry: cornerHeight)
        appendShape(shape.map { $0.applying(transform) })
    }

    public func addEllipse(in rect: CGRect, transform: CGAffineTransform = .identity) {
        addRoundedRect(in: rect, cornerWidth: rect.width / 2, cornerHeight: rect.height / 2, transform: transform)
    }

    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat,
                       clockwise: Bool, transform: CGAffineTransform = .identity) {
        guard center.x.isFinite, center.y.isFinite, radius.isFinite, radius >= 0,
              startAngle.isFinite, endAngle.isFinite else { return }
        let circle = CGFloat.pi * 2
        let delta = endAngle - startAngle
        guard delta.isFinite else { return }
        var sweep = delta
        if clockwise && delta > 0 || !clockwise && delta < 0 {
            let remainder = delta.truncatingRemainder(dividingBy: circle)
            if abs(delta) == circle { sweep = -delta }
            else if remainder == 0 { sweep = 0 }
            else { sweep = clockwise ? remainder - circle : remainder + circle }
        }
        // Keep an untrusted, finite coordinate from allocating an unbounded path.
        guard abs(sweep) <= 16_777_216 else { return }
        let first = CGPoint(x: center.x + radius * cos(startAngle), y: center.y + radius * sin(startAngle))
        let last = CGPoint(x: center.x + radius * cos(endAngle), y: center.y + radius * sin(endAngle))
        edit { trail in
            let firstPoint = first.applying(transform)
            if trail.isEmpty { trail.append(.move(firstPoint)) }
            else if Self.currentPoint(in: trail) != firstPoint { trail.append(.line(firstPoint)) }
            guard radius > 0, sweep != 0 else { return }
            let curves = PathCurves.arcSegments(center: center, radius: radius, startAngle: startAngle,
                                                sweep: sweep, first: first, last: last)
            trail.append(contentsOf: curves.map { $0.applying(transform) })
        }
    }

    public func addArc(tangent1End corner: CGPoint, tangent2End end: CGPoint, radius: CGFloat,
                       transform: CGAffineTransform = .identity) {
        edit { trail in
            guard let current = Self.currentPoint(in: trail) else { return }
            let start = current.applying(transform.inverted())
            let part = PathCurves.tangentArc(from: start, corner: corner, toward: end, radius: radius)
            trail.append(contentsOf: part.map { $0.applying(transform) })
        }
    }
}
