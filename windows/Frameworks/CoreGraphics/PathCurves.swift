import Foundation
#if os(macOS)
import CoreGraphics
#endif

struct PathExtent {
    private var minX = CGFloat.infinity
    private var minY = CGFloat.infinity
    private var maxX = -CGFloat.infinity
    private var maxY = -CGFloat.infinity

    mutating func include(_ point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        minX = min(minX, point.x)
        minY = min(minY, point.y)
        maxX = max(maxX, point.x)
        maxY = max(maxY, point.y)
    }

    var rect: CGRect {
        guard minX <= maxX, minY <= maxY else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

enum PathCurves {
    static func quadraticExtremum(_ start: CGFloat, _ control: CGFloat, _ end: CGFloat) -> [CGFloat] {
        let slope = start - 2 * control + end
        guard slope != 0 else { return [] }
        let t = (start - control) / slope
        return t > 0 && t < 1 ? [t] : []
    }

    static func cubicExtrema(_ start: CGFloat, _ c1: CGFloat, _ c2: CGFloat, _ end: CGFloat) -> [CGFloat] {
        let first = c1 - start
        let middle = c2 - c1
        let last = end - c2
        let a = first - 2 * middle + last
        let b = 2 * (middle - first)
        if a == 0 {
            guard b != 0 else { return [] }
            let t = -first / b
            return t > 0 && t < 1 ? [t] : []
        }
        let discriminant = b * b - 4 * a * first
        guard discriminant >= 0 else { return [] }
        let root = discriminant.squareRoot()
        let q = -0.5 * (b + (b >= 0 ? root : -root))
        if q == 0 {
            let t = -b / (2 * a)
            return t > 0 && t < 1 ? [t] : []
        }
        return [q / a, first / q].filter { $0 > 0 && $0 < 1 }
    }

    static func quad(_ start: CGPoint, _ control: CGPoint, _ end: CGPoint, _ t: CGFloat) -> CGPoint {
        interpolate(interpolate(start, control, t), interpolate(control, end, t), t)
    }

    static func cubic(_ start: CGPoint, _ first: CGPoint, _ second: CGPoint, _ end: CGPoint, _ t: CGFloat) -> CGPoint {
        interpolate(quad(start, first, second, t), quad(first, second, end, t), t)
    }

    private static func interpolate(_ start: CGPoint, _ end: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
    }

    private static func distanceSquared(_ point: CGPoint, _ start: CGPoint, _ end: CGPoint) -> CGFloat {
        let x = end.x - start.x
        let y = end.y - start.y
        let lengthSquared = x * x + y * y
        let projection: CGFloat
        if lengthSquared > 0 {
            projection = min(1, max(0, ((point.x - start.x) * x + (point.y - start.y) * y) / lengthSquared))
        } else {
            projection = 0
        }
        let pointX = point.x - (start.x + x * projection)
        let pointY = point.y - (start.y + y * projection)
        return pointX * pointX + pointY * pointY
    }

    static func onSegment(_ point: CGPoint, _ start: CGPoint, _ end: CGPoint, tolerance: CGFloat) -> Bool {
        distanceSquared(point, start, end) <= tolerance * tolerance
    }

    static func flattenQuad(_ start: CGPoint, _ control: CGPoint, _ end: CGPoint, _ tolerance: CGFloat,
                            remaining: Int, into output: inout [CGPoint]) {
        if remaining == 0 || onSegment(control, start, end, tolerance: tolerance) {
            output.append(end)
            return
        }
        let left = interpolate(start, control, 0.5)
        let right = interpolate(control, end, 0.5)
        let middle = interpolate(left, right, 0.5)
        flattenQuad(start, left, middle, tolerance, remaining: remaining - 1, into: &output)
        flattenQuad(middle, right, end, tolerance, remaining: remaining - 1, into: &output)
    }

    static func flattenCubic(_ start: CGPoint, _ first: CGPoint, _ second: CGPoint, _ end: CGPoint,
                             _ tolerance: CGFloat, remaining: Int, into output: inout [CGPoint]) {
        if remaining == 0 || (onSegment(first, start, end, tolerance: tolerance)
            && onSegment(second, start, end, tolerance: tolerance)) {
            output.append(end)
            return
        }
        let left = interpolate(start, first, 0.5)
        let middle = interpolate(first, second, 0.5)
        let right = interpolate(second, end, 0.5)
        let leftControl = interpolate(left, middle, 0.5)
        let rightControl = interpolate(middle, right, 0.5)
        let midpoint = interpolate(leftControl, rightControl, 0.5)
        flattenCubic(start, left, leftControl, midpoint, tolerance, remaining: remaining - 1, into: &output)
        flattenCubic(midpoint, rightControl, right, end, tolerance, remaining: remaining - 1, into: &output)
    }

    static func tangentArc(from start: CGPoint, corner: CGPoint, toward end: CGPoint,
                           radius: CGFloat) -> [CGPath.Element] {
        guard radius > 0, radius.isFinite else { return [.line(corner)] }
        let startLength = hypot(start.x - corner.x, start.y - corner.y)
        let endLength = hypot(end.x - corner.x, end.y - corner.y)
        guard startLength > 0, endLength > 0, startLength.isFinite, endLength.isFinite else { return [.line(corner)] }
        let ux = (start.x - corner.x) / startLength
        let uy = (start.y - corner.y) / startLength
        let vx = (end.x - corner.x) / endLength
        let vy = (end.y - corner.y) / endLength
        let dot = min(1, max(-1, ux * vx + uy * vy))
        let cross = ux * vy - uy * vx
        guard abs(cross) > 1e-12 else { return [.line(corner)] }

        let halfAngle = acos(dot) / 2
        let tangentDistance = radius / tan(halfAngle)
        let first = CGPoint(x: corner.x + ux * tangentDistance, y: corner.y + uy * tangentDistance)
        let last = CGPoint(x: corner.x + vx * tangentDistance, y: corner.y + vy * tangentDistance)
        // The interior lies on the opposite side of the incoming direction (-u).
        let turn: CGFloat = cross < 0 ? 1 : -1
        let center = CGPoint(x: first.x + turn * uy * radius, y: first.y - turn * ux * radius)
        guard first.x.isFinite, first.y.isFinite, last.x.isFinite, last.y.isFinite,
              center.x.isFinite, center.y.isFinite else { return [.line(corner)] }

        let startAngle = atan2(first.y - center.y, first.x - center.x)
        let sweep = turn * (.pi - 2 * halfAngle)
        return [.line(first)] + arcSegments(center: center, radius: radius, startAngle: startAngle,
                                            sweep: sweep, first: first, last: last)
    }

    static func arcSegments(center: CGPoint, radius: CGFloat, startAngle: CGFloat,
                            sweep: CGFloat, first: CGPoint, last: CGPoint) -> [CGPath.Element] {
        let count = max(1, Int(ceil(abs(sweep) / (.pi / 2))))
        let step = sweep / CGFloat(count)
        var elements: [CGPath.Element] = []
        var from = first
        for index in 0..<count {
            let a = startAngle + step * CGFloat(index)
            let b = a + step
            let distance = (4 / CGFloat(3)) * tan(step / 4) * radius
            let to = index == count - 1
                ? last
                : CGPoint(x: center.x + radius * cos(b), y: center.y + radius * sin(b))
            let c1 = CGPoint(x: from.x - sin(a) * distance, y: from.y + cos(a) * distance)
            let c2 = CGPoint(x: to.x + sin(b) * distance, y: to.y - cos(b) * distance)
            elements.append(.curve(control1: c1, control2: c2, to: to))
            from = to
        }
        return elements
    }
}
