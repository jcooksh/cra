import AppKit
import CoreGraphics

public struct RadialGradient: View, ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let startRadius: CGFloat
    let endRadius: CGFloat

    public init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.gradient = gradient
        self.center = center
        self.startRadius = startRadius
        self.endRadius = endRadius
    }

    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.init(gradient: Gradient(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius)
    }

    public var body: Never { fatalError("RadialGradient is rendered by its host") }
}

public extension Shape {
    func fill(_ gradient: RadialGradient) -> RadialGradientFill<Self> {
        RadialGradientFill(shape: self, gradient: gradient)
    }
}

public struct RadialGradientFill<PaintedShape: Shape>: View {
    let shape: PaintedShape
    let gradient: RadialGradient

    public var body: Never { fatalError("RadialGradientFill is rendered by its host") }
}

struct HostedRadialGradient: Equatable {
    let colors: [CGColor]
    let locations: [CGFloat]
    let center: CGPoint
    let startRadius: CGFloat
    let endRadius: CGFloat

    @MainActor init(_ gradient: RadialGradient) {
        let stops = gradient.gradient.stops.filter { $0.location.isFinite }.sorted { $0.location < $1.location }
        colors = stops.map { $0.color.native.cgColor }
        locations = stops.map { min(1, max(0, $0.location)) }
        // Layer coordinates rise from the bottom. The SwiftUI shape is drawn top-down.
        center = CGPoint(x: gradient.center.x, y: 1 - gradient.center.y)
        startRadius = gradient.startRadius.isFinite ? max(0, gradient.startRadius) : 0
        endRadius = gradient.endRadius.isFinite ? max(0, gradient.endRadius) : 0
    }

    func configure(_ layer: CAGradientLayer, size: CGSize) {
        guard !colors.isEmpty, size.width > 0, size.height > 0 else {
            layer.type = .axial
            layer.colors = []
            layer.locations = []
            return
        }
        let outer = max(startRadius, endRadius)
        guard outer > 0 else {
            layer.type = .axial
            layer.colors = colors.last.map { [$0] } ?? []
            layer.locations = [0]
            layer.startPoint = .zero
            layer.endPoint = CGPoint(x: 1, y: 0)
            return
        }
        let mapped: [(CGColor, CGFloat)]
        if startRadius <= endRadius {
            let span = endRadius - startRadius
            mapped = zip(colors, locations).map { color, t in
                (color, min(1, max(0, (startRadius + t * span) / outer)))
            }
        } else {
            let span = startRadius - endRadius
            mapped = zip(colors, locations).reversed().map { color, t in
                (color, min(1, max(0, (startRadius - t * span) / outer)))
            }
        }
        layer.type = .radial
        layer.colors = mapped.map(\.0)
        layer.locations = mapped.map { NSNumber(value: Double($0.1)) }
        layer.startPoint = center
        layer.endPoint = CGPoint(x: center.x + outer / size.width, y: center.y + outer / size.height)
    }
}
