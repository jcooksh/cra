import Foundation
#if os(macOS)
import CoreGraphics
#endif

extension CGPath {
    /// Expands this path's stroke into a filled outline polygon path.
    public func copy(strokingWithWidth lineWidth: CGFloat, lineCap: CGLineCap, lineJoin: CGLineJoin,
                     miterLimit: CGFloat, transform: CGAffineTransform = .identity) -> CGPath {
        guard lineWidth.isFinite, lineWidth > 0 else { return CGMutablePath() }
        let half = lineWidth / 2
        let limit = miterLimit.isFinite && miterLimit > 0 ? miterLimit : 10
        let tolerance: CGFloat = max(0.15, min(0.5, half * 0.05))
        let result = CGMutablePath()

        for subpath in flattenedSubpaths(tolerance: tolerance) {
            let points = PathStrokeBuilder.deduplicated(subpath.points, closed: subpath.closed)
            guard !points.isEmpty else { continue }
            if points.count == 1 {
                PathStrokeBuilder.appendPointCap(points[0], half: half, cap: lineCap, to: result, transform: transform)
            } else if subpath.closed {
                PathStrokeBuilder.appendClosedStroke(points, half: half, join: lineJoin, miterLimit: limit,
                                                     to: result, transform: transform)
            } else {
                PathStrokeBuilder.appendOpenStroke(points, half: half, cap: lineCap, join: lineJoin,
                                                   miterLimit: limit, to: result, transform: transform)
            }
        }
        return result
    }

    public func union(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.combine(self, other, rule: rule) { $0 || $1 }
    }

    public func subtracting(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.combine(self, other, rule: rule) { $0 && !$1 }
    }

    public func intersection(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.combine(self, other, rule: rule) { $0 && $1 }
    }

    public func symmetricDifference(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.combine(self, other, rule: rule) { $0 != $1 }
    }

    public func normalized(using rule: CGPathFillRule = .evenOdd) -> CGPath {
        union(CGMutablePath(), using: rule)
    }

    public func lineIntersection(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.clipLines(self, against: other, keepInside: true, rule: rule)
    }

    public func lineSubtraction(_ other: CGPath, using rule: CGPathFillRule = .evenOdd) -> CGPath {
        PathBooleanOps.clipLines(self, against: other, keepInside: false, rule: rule)
    }
}

private enum PathStrokeBuilder {
    static func deduplicated(_ raw: [CGPoint], closed: Bool) -> [CGPoint] {
        var pts: [CGPoint] = []
        for p in raw where p.x.isFinite && p.y.isFinite {
            if let last = pts.last, hypot(p.x - last.x, p.y - last.y) <= 1e-6 { continue }
            pts.append(p)
        }
        if closed, pts.count > 1, let first = pts.first, let last = pts.last,
           hypot(first.x - last.x, first.y - last.y) <= 1e-6 {
            pts.removeLast()
        }
        return pts
    }

    static func appendPointCap(_ center: CGPoint, half: CGFloat, cap: CGLineCap,
                               to output: CGMutablePath, transform: CGAffineTransform) {
        switch cap {
        case .butt:
            return
        case .square:
            let rect = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
            output.addRect(rect, transform: transform)
        case .round:
            let rect = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
            output.addEllipse(in: rect, transform: transform)
        }
    }

    static func appendOpenStroke(_ pts: [CGPoint], half: CGFloat, cap: CGLineCap, join: CGLineJoin,
                                 miterLimit: CGFloat, to output: CGMutablePath, transform: CGAffineTransform) {
        let n = pts.count
        var dirs: [CGPoint] = []
        dirs.reserveCapacity(n - 1)
        for i in 0..<(n - 1) {
            let dx = pts[i + 1].x - pts[i].x, dy = pts[i + 1].y - pts[i].y
            let len = hypot(dx, dy)
            dirs.append(len > 0 ? CGPoint(x: dx / len, y: dy / len) : CGPoint(x: 1, y: 0))
        }

        var outline: [CGPoint] = []
        // Forward (left) side
        let startLeft = leftOffset(pts[0], dir: dirs[0], half: half)
        outline.append(startLeft)
        for i in 1..<(n - 1) {
            appendJoin(at: pts[i], inDir: dirs[i - 1], outDir: dirs[i], half: half,
                       join: join, miterLimit: miterLimit, into: &outline)
        }
        let endLeft = leftOffset(pts[n - 1], dir: dirs[n - 2], half: half)
        outline.append(endLeft)

        // End cap
        appendCap(at: pts[n - 1], dir: dirs[n - 2], half: half, cap: cap, into: &outline)

        // Backward (right) side, walking in reverse
        let revEndLeft = leftOffset(pts[n - 1], dir: negate(dirs[n - 2]), half: half)
        outline.append(revEndLeft)
        for i in stride(from: n - 2, through: 1, by: -1) {
            appendJoin(at: pts[i], inDir: negate(dirs[i]), outDir: negate(dirs[i - 1]), half: half,
                       join: join, miterLimit: miterLimit, into: &outline)
        }
        let revStartLeft = leftOffset(pts[0], dir: negate(dirs[0]), half: half)
        outline.append(revStartLeft)

        // Start cap
        appendCap(at: pts[0], dir: negate(dirs[0]), half: half, cap: cap, into: &outline)

        appendPolygon(outline, to: output, transform: transform)
    }

    static func appendClosedStroke(_ pts: [CGPoint], half: CGFloat, join: CGLineJoin,
                                   miterLimit: CGFloat, to output: CGMutablePath, transform: CGAffineTransform) {
        let n = pts.count
        var dirs: [CGPoint] = []
        dirs.reserveCapacity(n)
        for i in 0..<n {
            let next = pts[(i + 1) % n]
            let dx = next.x - pts[i].x, dy = next.y - pts[i].y
            let len = hypot(dx, dy)
            dirs.append(len > 0 ? CGPoint(x: dx / len, y: dy / len) : CGPoint(x: 1, y: 0))
        }

        var leftRing: [CGPoint] = []
        var rightRing: [CGPoint] = []
        for i in 0..<n {
            let prevDir = dirs[(i + n - 1) % n]
            let nextDir = dirs[i]
            appendJoin(at: pts[i], inDir: prevDir, outDir: nextDir, half: half,
                       join: join, miterLimit: miterLimit, into: &leftRing)
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            let prevDir = negate(dirs[i])
            let nextDir = negate(dirs[(i + n - 1) % n])
            appendJoin(at: pts[i], inDir: prevDir, outDir: nextDir, half: half,
                       join: join, miterLimit: miterLimit, into: &rightRing)
        }
        appendPolygon(leftRing, to: output, transform: transform)
        appendPolygon(rightRing, to: output, transform: transform)
    }

    private static func negate(_ v: CGPoint) -> CGPoint { CGPoint(x: -v.x, y: -v.y) }
    private static func leftNormal(_ dir: CGPoint) -> CGPoint { CGPoint(x: -dir.y, y: dir.x) }
    private static func leftOffset(_ p: CGPoint, dir: CGPoint, half: CGFloat) -> CGPoint {
        let n = leftNormal(dir)
        return CGPoint(x: p.x + n.x * half, y: p.y + n.y * half)
    }

    private static func appendCap(at p: CGPoint, dir: CGPoint, half: CGFloat, cap: CGLineCap,
                                  into outline: inout [CGPoint]) {
        let n = leftNormal(dir)
        switch cap {
        case .butt:
            break
        case .square:
            outline.append(CGPoint(x: p.x + (n.x + dir.x) * half, y: p.y + (n.y + dir.y) * half))
            outline.append(CGPoint(x: p.x + (-n.x + dir.x) * half, y: p.y + (-n.y + dir.y) * half))
        case .round:
            let startAngle = atan2(n.y, n.x)
            let steps = max(8, Int(ceil(CGFloat.pi * half / 2.5)))
            let clamped = min(steps, 32)
            for step in 1..<clamped {
                let angle = startAngle - CGFloat.pi * CGFloat(step) / CGFloat(clamped)
                outline.append(CGPoint(x: p.x + cos(angle) * half, y: p.y + sin(angle) * half))
            }
        }
    }

    private static func appendJoin(at p: CGPoint, inDir: CGPoint, outDir: CGPoint, half: CGFloat,
                                   join: CGLineJoin, miterLimit: CGFloat, into outline: inout [CGPoint]) {
        let n1 = leftNormal(inDir)
        let n2 = leftNormal(outDir)
        let p1 = CGPoint(x: p.x + n1.x * half, y: p.y + n1.y * half)
        let p2 = CGPoint(x: p.x + n2.x * half, y: p.y + n2.y * half)
        let cross = inDir.x * outDir.y - inDir.y * outDir.x
        let dot = min(1, max(-1, inDir.x * outDir.x + inDir.y * outDir.y))

        if abs(cross) < 1e-6 && dot > 0 {
            outline.append(p1)
            return
        }

        // Outer corner on the left side occurs when turning right (cross < 0).
        if cross < 0 {
            outline.append(p1)
            switch join {
            case .bevel:
                outline.append(p2)
            case .miter:
                let denom = 1 + dot
                if denom > 1e-9 {
                    let miterLen = half / sqrt(denom / 2)
                    if miterLen <= half * miterLimit {
                        let bx = n1.x + n2.x, by = n1.y + n2.y
                        let blen = hypot(bx, by)
                        if blen > 1e-9 {
                            outline.append(CGPoint(x: p.x + bx / blen * miterLen, y: p.y + by / blen * miterLen))
                        }
                    }
                }
                outline.append(p2)
            case .round:
                let a1 = atan2(n1.y, n1.x)
                let a2 = atan2(n2.y, n2.x)
                var sweep = a2 - a1
                while sweep > 0 { sweep -= CGFloat.pi * 2 }
                while sweep < -CGFloat.pi * 2 { sweep += CGFloat.pi * 2 }
                let steps = max(2, min(24, Int(ceil(abs(sweep) * half / 2.5))))
                for step in 1..<steps {
                    let angle = a1 + sweep * CGFloat(step) / CGFloat(steps)
                    outline.append(CGPoint(x: p.x + cos(angle) * half, y: p.y + sin(angle) * half))
                }
                outline.append(p2)
            }
        } else {
            // Inner corner: connect cleanly via the bevel points (or intersection).
            outline.append(p1)
            outline.append(p2)
        }
    }

    private static func appendPolygon(_ pts: [CGPoint], to output: CGMutablePath, transform: CGAffineTransform) {
        let clean = deduplicated(pts, closed: true)
        guard clean.count >= 3 else { return }
        output.move(to: clean[0], transform: transform)
        for p in clean.dropFirst() { output.addLine(to: p, transform: transform) }
        output.closeSubpath()
    }
}

private enum PathBooleanOps {
    private struct Edge {
        let start: CGPoint
        let end: CGPoint
    }

    private struct GridPoint: Hashable {
        let x: Int64
        let y: Int64
    }

    private struct EdgeKey: Hashable {
        let a: GridPoint
        let b: GridPoint
    }

    static func combine(_ a: CGPath, _ b: CGPath, rule: CGPathFillRule,
                        predicate: (Bool, Bool) -> Bool) -> CGPath {
        let polysA = closedPolygons(from: a)
        let polysB = closedPolygons(from: b)
        if polysA.isEmpty && polysB.isEmpty { return CGMutablePath() }

        var allEdges: [Edge] = []
        for poly in polysA { appendEdges(of: poly, to: &allEdges) }
        for poly in polysB { appendEdges(of: poly, to: &allEdges) }
        guard !allEdges.isEmpty else { return CGMutablePath() }

        // Guard against pathological O(N^2) inputs.
        if allEdges.count > 2500 {
            let fallback = CGMutablePath()
            fallback.addPath(a)
            if predicate(false, true) || predicate(true, false) { fallback.addPath(b) }
            return fallback
        }

        let bounds = a.boundingBox.union(b.boundingBox)
        let extent = max(1, max(bounds.width.isFinite ? bounds.width : 1, bounds.height.isFinite ? bounds.height : 1))
        let gridScale: CGFloat = 10_000 / extent

        func quantize(_ p: CGPoint) -> GridPoint {
            GridPoint(x: Int64((p.x * gridScale).rounded()), y: Int64((p.y * gridScale).rounded()))
        }

        // Split every edge at all pairwise intersections.
        var splitEdges: [Edge] = []
        splitEdges.reserveCapacity(allEdges.count * 2)
        for i in 0..<allEdges.count {
            let e = allEdges[i]
            var params: [CGFloat] = [0, 1]
            let minX = min(e.start.x, e.end.x) - 1e-6, maxX = max(e.start.x, e.end.x) + 1e-6
            let minY = min(e.start.y, e.end.y) - 1e-6, maxY = max(e.start.y, e.end.y) + 1e-6
            for j in 0..<allEdges.count where j != i {
                let f = allEdges[j]
                if max(f.start.x, f.end.x) < minX || min(f.start.x, f.end.x) > maxX ||
                   max(f.start.y, f.end.y) < minY || min(f.start.y, f.end.y) > maxY {
                    continue
                }
                collectIntersections(e, f, into: &params)
            }
            params.sort()
            var prevT: CGFloat = 0
            for t in params.dropFirst() {
                guard t - prevT > 1e-6 else { continue }
                let p0 = lerp(e.start, e.end, prevT)
                let p1 = lerp(e.start, e.end, t)
                if hypot(p1.x - p0.x, p1.y - p0.y) > 1e-6 {
                    splitEdges.append(Edge(start: p0, end: p1))
                }
                prevT = t
            }
        }

        // Keep elementary edges lying on the true boolean boundary, oriented with interior on the left.
        var kept: [Edge] = []
        var seen: Set<EdgeKey> = []
        for edge in splitEdges {
            let dx = edge.end.x - edge.start.x
            let dy = edge.end.y - edge.start.y
            let len = hypot(dx, dy)
            guard len > 1e-6 else { continue }
            let mid = CGPoint(x: (edge.start.x + edge.end.x) * 0.5, y: (edge.start.y + edge.end.y) * 0.5)
            let nx = -dy / len, ny = dx / len
            let delta = min(extent * 1e-4, max(1e-6, len * 0.05))
            let leftPt = CGPoint(x: mid.x + nx * delta, y: mid.y + ny * delta)
            let rightPt = CGPoint(x: mid.x - nx * delta, y: mid.y - ny * delta)

            let leftIn = predicate(contains(leftPt, in: polysA, rule: rule), contains(leftPt, in: polysB, rule: rule))
            let rightIn = predicate(contains(rightPt, in: polysA, rule: rule), contains(rightPt, in: polysB, rule: rule))
            guard leftIn != rightIn else { continue }

            let oriented = leftIn ? edge : Edge(start: edge.end, end: edge.start)
            let key = EdgeKey(a: quantize(oriented.start), b: quantize(oriented.end))
            guard key.a != key.b, seen.insert(key).inserted else { continue }
            kept.append(oriented)
        }

        guard !kept.isEmpty else { return CGMutablePath() }

        // Chain oriented boundary edges into closed contours.
        var outgoing: [GridPoint: [Int]] = [:]
        for (idx, edge) in kept.enumerated() {
            outgoing[quantize(edge.start), default: []].append(idx)
        }

        var used = [Bool](repeating: false, count: kept.count)
        let result = CGMutablePath()
        for startIdx in 0..<kept.count where !used[startIdx] {
            var loop: [CGPoint] = [kept[startIdx].start, kept[startIdx].end]
            used[startIdx] = true
            let originKey = quantize(kept[startIdx].start)
            var currentKey = quantize(kept[startIdx].end)
            var prevDir = unitDirection(kept[startIdx])

            var safety = kept.count + 1
            while currentKey != originKey, safety > 0 {
                safety -= 1
                guard let candidates = outgoing[currentKey] else { break }
                var chosen: Int?
                var bestScore: CGFloat = -.infinity
                for cand in candidates where !used[cand] {
                    let dir = unitDirection(kept[cand])
                    let cross = prevDir.x * dir.y - prevDir.y * dir.x
                    let dot = prevDir.x * dir.x + prevDir.y * dir.y
                    // Prefer minimal left turn to keep nested contours separated.
                    let angle = atan2(cross, dot)
                    let score = angle <= 0 ? angle + CGFloat.pi * 2 : angle
                    if chosen == nil || score < bestScore {
                        chosen = cand
                        bestScore = score
                    }
                }
                guard let nextIdx = chosen else { break }
                used[nextIdx] = true
                loop.append(kept[nextIdx].end)
                currentKey = quantize(kept[nextIdx].end)
                prevDir = unitDirection(kept[nextIdx])
            }

            if currentKey == originKey, loop.count >= 4 {
                result.move(to: loop[0])
                for p in loop.dropFirst().dropLast() { result.addLine(to: p) }
                result.closeSubpath()
            }
        }
        return result
    }

    static func clipLines(_ lines: CGPath, against mask: CGPath, keepInside: Bool, rule: CGPathFillRule) -> CGPath {
        let maskPolys = closedPolygons(from: mask)
        var maskEdges: [Edge] = []
        for poly in maskPolys { appendEdges(of: poly, to: &maskEdges) }
        let result = CGMutablePath()
        for subpath in lines.flattenedSubpaths(tolerance: 0.5) where subpath.points.count >= 2 {
            for i in 0..<(subpath.points.count - 1) {
                let seg = Edge(start: subpath.points[i], end: subpath.points[i + 1])
                var params: [CGFloat] = [0, 1]
                for mEdge in maskEdges { collectIntersections(seg, mEdge, into: &params) }
                params.sort()
                var prevT: CGFloat = 0
                for t in params.dropFirst() {
                    guard t - prevT > 1e-6 else { continue }
                    let p0 = lerp(seg.start, seg.end, prevT)
                    let p1 = lerp(seg.start, seg.end, t)
                    let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
                    if contains(mid, in: maskPolys, rule: rule) == keepInside {
                        result.move(to: p0)
                        result.addLine(to: p1)
                    }
                    prevT = t
                }
            }
        }
        return result
    }

    private static func closedPolygons(from path: CGPath) -> [[CGPoint]] {
        let bounds = path.boundingBox
        let extent = max(1, max(bounds.width.isFinite ? bounds.width : 1, bounds.height.isFinite ? bounds.height : 1))
        let tolerance = max(0.2, min(0.75, extent * 0.002))
        var polys: [[CGPoint]] = []
        for subpath in path.flattenedSubpaths(tolerance: tolerance) {
            let clean = PathStrokeBuilder.deduplicated(subpath.points, closed: true)
            if clean.count >= 3 { polys.append(clean) }
        }
        return polys
    }

    private static func appendEdges(of poly: [CGPoint], to output: inout [Edge]) {
        guard poly.count >= 3 else { return }
        for i in 0..<poly.count {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            if hypot(b.x - a.x, b.y - a.y) > 1e-6 {
                output.append(Edge(start: a, end: b))
            }
        }
    }

    private static func collectIntersections(_ e: Edge, _ f: Edge, into params: inout [CGFloat]) {
        let rx = e.end.x - e.start.x, ry = e.end.y - e.start.y
        let sx = f.end.x - f.start.x, sy = f.end.y - f.start.y
        let denom = rx * sy - ry * sx
        let qpx = f.start.x - e.start.x, qpy = f.start.y - e.start.y
        if abs(denom) > 1e-10 {
            let t = (qpx * sy - qpy * sx) / denom
            let u = (qpx * ry - qpy * rx) / denom
            if t > 1e-6 && t < 1 - 1e-6 && u >= -1e-6 && u <= 1 + 1e-6 {
                params.append(t)
            }
        } else {
            // Check collinearity and project f's endpoints onto e.
            let cross = qpx * ry - qpy * rx
            let rLenSq = rx * rx + ry * ry
            guard rLenSq > 1e-12, abs(cross) <= 1e-6 * sqrt(rLenSq) else { return }
            let t0 = ((f.start.x - e.start.x) * rx + (f.start.y - e.start.y) * ry) / rLenSq
            let t1 = ((f.end.x - e.start.x) * rx + (f.end.y - e.start.y) * ry) / rLenSq
            if t0 > 1e-6 && t0 < 1 - 1e-6 { params.append(t0) }
            if t1 > 1e-6 && t1 < 1 - 1e-6 { params.append(t1) }
        }
    }

    private static func contains(_ point: CGPoint, in polys: [[CGPoint]], rule: CGPathFillRule) -> Bool {
        var crossings = 0
        var winding = 0
        for poly in polys where poly.count >= 3 {
            var prev = poly[poly.count - 1]
            for next in poly {
                defer { prev = next }
                guard (prev.y > point.y) != (next.y > point.y) else { continue }
                let x = prev.x + (point.y - prev.y) * (next.x - prev.x) / (next.y - prev.y)
                if x > point.x {
                    crossings += 1
                    winding += next.y > prev.y ? 1 : -1
                }
            }
        }
        return rule == .evenOdd ? (crossings % 2 != 0) : (winding != 0)
    }

    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    private static func unitDirection(_ edge: Edge) -> CGPoint {
        let dx = edge.end.x - edge.start.x, dy = edge.end.y - edge.start.y
        let len = hypot(dx, dy)
        return len > 0 ? CGPoint(x: dx / len, y: dy / len) : CGPoint(x: 1, y: 0)
    }
}
