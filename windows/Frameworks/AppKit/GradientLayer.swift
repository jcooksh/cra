import Foundation
import CoreGraphics

public enum CAGradientLayerType { case axial, radial, conic }

public final class CAGradientLayer: CALayer {
    public var colors: [Any]? { didSet { clearRaster("colors") } }
    public var locations: [NSNumber]? { didSet { clearRaster("locations") } }
    public var startPoint = CGPoint(x: 0.5, y: 0) { didSet { if startPoint != oldValue { clearRaster("startPoint") } } }
    public var endPoint = CGPoint(x: 0.5, y: 1) { didSet { if endPoint != oldValue { clearRaster("endPoint") } } }
    public var type: CAGradientLayerType = .axial { didSet { if type != oldValue { clearRaster("type") } } }

    private var cached: GradientRaster?
    private var conicSweep: (start: Double, end: Double)?

    /// SwiftUI supplies actual screen-space angles, including sweeps other than one turn.
    @_spi(WindowsHosting) public func setConicSweep(from start: Double, to end: Double) {
        guard conicSweep?.start != start || conicSweep?.end != end else { return }
        conicSweep = (start, end)
        clearRaster("conicSweep")
    }

    private func clearRaster(_ key: String) {
        cached = nil
        propertyChanged(key)
    }

    public override func presentation() -> CAGradientLayer? { super.presentation() as? CAGradientLayer }

    func snapshotGradient() -> CAGradientLayer {
        let snapshot = CAGradientLayer(snapshot: ())
        snapshot.colors = colors
        snapshot.locations = locations
        snapshot.startPoint = startPoint
        snapshot.endPoint = endPoint
        snapshot.type = type
        return snapshot
    }

    func raster(in bounds: CGRect, transform: CGAffineTransform, flipped: Bool) -> GradientRaster? {
        guard let size = LayerRasterSize(bounds.size, transform: transform), let colors, !colors.isEmpty else { return nil }
        let aspect = bounds.width / bounds.height
        if let cached, cached.size == size, cached.aspect == aspect, cached.flipped == flipped { return cached }
        let stops = colors.compactMap { $0 as? CGColor }
        guard stops.count == colors.count else { return nil }
        let positions = locations?.map(\.doubleValue) ?? stops.indices.map { Double($0) / Double(max(1, stops.count - 1)) }
        guard positions.count == stops.count, positions.allSatisfy({ (0...1).contains($0) }),
              zip(positions, positions.dropFirst()).allSatisfy({ $0 <= $1 }),
              let parameter = gradientParameter(aspect: aspect) else { return nil }
        var pixels = Data(count: size.width * size.height * 4)
        pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            for row in 0..<size.height {
                let topDown = (Double(row) + 0.5) / Double(size.height)
                let y = flipped ? topDown : 1 - topDown
                for column in 0..<size.width {
                    let x = (Double(column) + 0.5) / Double(size.width)
                    let fraction = parameter(x, y)
                    let index = (row * size.width + column) * 4
                    var next = 0
                    while next < positions.count && fraction >= positions[next] { next += 1 }
                    let a = stops[max(0, next - 1)]
                    let b = stops[min(next, stops.count - 1)]
                    let mix = next == 0 || next == stops.count ? 0 :
                        (fraction - positions[next - 1]) / (positions[next] - positions[next - 1])
                    func byte(_ component: CGFloat) -> UInt8 {
                        UInt8((min(1, max(0, component)) * 255).rounded())
                    }
                    let alpha = a.alpha + (b.alpha - a.alpha) * mix
                    buffer[index] = byte((a.blue + (b.blue - a.blue) * mix) * alpha)
                    buffer[index + 1] = byte((a.green + (b.green - a.green) * mix) * alpha)
                    buffer[index + 2] = byte((a.red + (b.red - a.red) * mix) * alpha)
                    buffer[index + 3] = byte(alpha)
                }
            }
        }
        let raster = GradientRaster(size: size, aspect: aspect, flipped: flipped, pixels: pixels)
        cached = raster
        return raster
    }

    private func gradientParameter(aspect: Double) -> ((Double, Double) -> Double)? {
        let sx = startPoint.x, sy = startPoint.y
        let dx = endPoint.x - sx, dy = endPoint.y - sy
        guard [sx, sy, dx, dy, aspect].allSatisfy(\.isFinite), aspect > 0 else { return nil }
        switch type {
        case .axial:
            let vx = dx * aspect
            let lengthSquared = vx * vx + dy * dy
            guard lengthSquared.isFinite, lengthSquared > 0 else { return nil }
            return { x, y in ((x - sx) * aspect * vx + (y - sy) * dy) / lengthSquared }
        case .radial:
            // Quartz stretches the radial field independently on both axes.
            // The signed offset from the center chooses the radii, not the orientation.
            guard dx != 0, dy != 0 else { return nil }
            return { x, y in hypot((x - sx) / dx, (y - sy) / dy) }
        case .conic:
            if let conicSweep {
                return angularParameter(center: CGPoint(x: sx, y: sy), aspect: aspect,
                                        start: conicSweep.start, end: conicSweep.end)
            }
            guard dx != 0 || dy != 0 else { return nil }
            let turn = 2 * Double.pi
            let direction = atan2(dy, dx * aspect)
            return { x, y in
                let phase = (atan2(y - sy, (x - sx) * aspect) - direction) / turn
                return phase - floor(phase)
            }
        }
    }

    private func angularParameter(center: CGPoint, aspect: Double, start: Double, end: Double)
        -> ((Double, Double) -> Double)? {
        let span = abs(end - start)
        guard span.isFinite else { return nil }
        let turn = 2 * Double.pi
        let direction: Double = end < start ? -1 : 1
        let origin = (span > turn ? end - direction * turn : start).truncatingRemainder(dividingBy: turn)
        let lastTurn = max(0, span - turn)
        let seam = span + (turn - span) / 2
        return { x, y in
            let angle = atan2(center.y - y, (x - center.x) * aspect)
            let cycle = direction * (angle - origin) / turn
            let position = (cycle - floor(cycle)) * turn
            if span >= turn { return (lastTurn + position) / span }
            if position < span { return position / span }
            return position < seam ? 1 : 0
        }
    }
}

struct LayerRasterSize: Equatable {
    let width: Int
    let height: Int

    init?(_ size: CGSize, transform: CGAffineTransform, rounding: FloatingPointRoundingRule = .down) {
        let pixelsWide = size.width * hypot(transform.a, transform.b)
        let pixelsHigh = size.height * hypot(transform.c, transform.d)
        guard pixelsWide.isFinite, pixelsHigh.isFinite, pixelsWide > 0, pixelsHigh > 0 else { return nil }
        // Retain the layer's aspect under a memory limit, including animated offscreen layers.
        let areaScale = sqrt(4_194_304 / pixelsWide / pixelsHigh)
        let scale = min(1, areaScale, 4096 / max(pixelsWide, pixelsHigh))
        let rule = scale < 1 ? .down : rounding
        width = max(1, Int((pixelsWide * scale).rounded(rule)))
        height = max(1, Int((pixelsHigh * scale).rounded(rule)))
    }
}

struct GradientRaster {
    let size: LayerRasterSize
    let aspect: CGFloat
    let flipped: Bool
    let pixels: Data
}
