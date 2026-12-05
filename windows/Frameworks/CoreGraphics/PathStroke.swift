import Foundation
#if os(macOS)
import CoreGraphics
#endif

struct FlattenedSubpath {
    let points: [CGPoint]
    let closed: Bool
}

private struct MeasuredSubpath {
    let outline: FlattenedSubpath
    let distances: [CGFloat]
    let length: CGFloat

    init(_ outline: FlattenedSubpath) {
        self.outline = outline
        var marks: [CGFloat] = [0]
        var distance: CGFloat = 0
        for (a, b) in zip(outline.points, outline.points.dropFirst()) {
            distance += hypot(b.x - a.x, b.y - a.y)
            marks.append(distance)
        }
        distances = marks
        length = distance
    }

    func append(to result: CGMutablePath, from start: CGFloat, to end: CGFloat) {
        if start <= 0 && end >= length {
            if outline.closed {
                result.addLines(between: Array(outline.points.dropLast()))
                result.closeSubpath()
            } else {
                result.addLines(between: outline.points)
            }
            return
        }
        var beginsSubpath = true
        for index in 1..<distances.count {
            let left = distances[index - 1]
            let right = distances[index]
            guard left < end else { break }
            guard right > start && right > left else { continue }
            let a = outline.points[index - 1]
            let b = outline.points[index]
            func position(at distance: CGFloat) -> CGPoint {
                let t = (distance - left) / (right - left)
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            if beginsSubpath {
                result.move(to: position(at: max(left, start)))
                beginsSubpath = false
            }
            result.addLine(to: position(at: min(right, end)))
        }
    }
}

extension CGPath {
    /// Measures in path space so nonuniform drawing transforms do not change the trim fraction.
    @_spi(WindowsDrawing)
    public func strokePortion(from start: CGFloat, to end: CGFloat, tolerance: CGFloat) -> CGPath? {
        guard start.isFinite, end.isFinite else { return nil }
        let lower = max(0, start)
        let upper = min(1, end)
        guard lower < upper else { return nil }
        if lower == 0 && upper == 1 { return self }

        let subpaths = flattenedSubpaths(tolerance: tolerance).map(MeasuredSubpath.init)
        let length = subpaths.reduce(0) { $0 + $1.length }
        guard length.isFinite, length > 0 else { return nil }
        let startDistance = lower * length
        let endDistance = upper * length
        let result = CGMutablePath()
        var preceding: CGFloat = 0
        for subpath in subpaths {
            let start = max(0, startDistance - preceding)
            let end = min(subpath.length, endDistance - preceding)
            if start < end { subpath.append(to: result, from: start, to: end) }
            preceding += subpath.length
            if preceding >= endDistance { break }
        }
        return result.isEmpty ? nil : result
    }
}

extension CGPath {
    @_spi(WindowsDrawing)
    public func dashedStrokePath(pattern: [CGFloat], phase: CGFloat, tolerance: CGFloat) -> CGPath? {
        guard !pattern.isEmpty, pattern.allSatisfy({ $0.isFinite && $0 > 0 }), phase.isFinite else { return nil }
        let lengths = pattern.count.isMultiple(of: 2) ? pattern : pattern + pattern
        let total = lengths.reduce(0, +)
        guard total.isFinite else { return nil }
        let result = CGMutablePath()
        for outline in flattenedSubpaths(tolerance: tolerance) {
            let path = MeasuredSubpath(outline)
            guard path.length.isFinite, path.length > 0 else { continue }
            var offset = phase.truncatingRemainder(dividingBy: total)
            if offset < 0 { offset += total }
            var index = 0
            while offset >= lengths[index] {
                offset -= lengths[index]
                index = (index + 1) % lengths.count
            }
            var distance: CGFloat = 0
            while distance < path.length {
                let end = min(path.length, distance + lengths[index] - offset)
                guard end > distance else { break }
                if index.isMultiple(of: 2) { path.append(to: result, from: distance, to: end) }
                distance = end
                offset = 0
                index = (index + 1) % lengths.count
            }
        }
        return result
    }
}
