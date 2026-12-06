import AppKit
import CoreGraphics

public struct Gradient {
    public struct Stop {
        public var color: Color
        public var location: CGFloat

        public init(color: Color, location: CGFloat) {
            self.color = color
            self.location = location
        }
    }

    public var stops: [Stop]

    public init(stops: [Stop]) { self.stops = stops }

    public init(colors: [Color]) {
        let divisions = CGFloat(max(1, colors.count - 1))
        stops = colors.enumerated().map { Stop(color: $0.element, location: CGFloat($0.offset) / divisions) }
    }
}

public struct LinearGradient: View, ShapeStyle {
    let gradient: Gradient
    let startPoint: UnitPoint
    let endPoint: UnitPoint

    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        self.gradient = gradient
        self.startPoint = startPoint
        self.endPoint = endPoint
    }

    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
    }

    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint)
    }

    public var body: Never { fatalError("LinearGradient is rendered by its host") }
}

public extension Shape {
    func fill(_ gradient: LinearGradient) -> LinearGradientFill<Self> {
        LinearGradientFill(shape: self, gradient: gradient)
    }
}

public struct LinearGradientFill<PaintedShape: Shape>: View {
    let shape: PaintedShape
    let gradient: LinearGradient

    public var body: Never { fatalError("LinearGradientFill is rendered by its host") }
}

struct HostedLinearGradient: Equatable {
    let colors: [CGColor]
    let locations: [CGFloat]
    let start: CGPoint
    let end: CGPoint

    @MainActor init(_ gradient: LinearGradient) {
        let stops = gradient.gradient.stops.filter { $0.location.isFinite }.sorted { $0.location < $1.location }
        // Layer coordinates rise from the bottom. The SwiftUI shape is drawn top-down.
        let source = CGPoint(x: gradient.startPoint.x, y: 1 - gradient.startPoint.y)
        let target = CGPoint(x: gradient.endPoint.x, y: 1 - gradient.endPoint.y)
        if source == target {
            colors = stops.last.map { [$0.color.native.cgColor] } ?? []
            locations = colors.isEmpty ? [] : [0]
            start = .zero
            end = CGPoint(x: 1, y: 0)
            return
        }
        // Expand the sampled axis to encompass exterior stops without moving the original unit endpoints.
        let lower = min(0, stops.first?.location ?? 0)
        let upper = max(1, stops.last?.location ?? 1)
        let span = upper - lower
        let dx = target.x - source.x
        let dy = target.y - source.y
        colors = stops.map { $0.color.native.cgColor }
        locations = stops.map { ($0.location - lower) / span }
        start = CGPoint(x: source.x + lower * dx, y: source.y + lower * dy)
        end = CGPoint(x: source.x + upper * dx, y: source.y + upper * dy)
    }

    func configure(_ layer: CAGradientLayer) {
        layer.type = .axial
        layer.colors = colors
        layer.locations = locations.map { NSNumber(value: Double($0)) }
        layer.startPoint = start
        layer.endPoint = end
    }
}
