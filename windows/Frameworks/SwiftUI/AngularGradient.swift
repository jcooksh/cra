@_spi(WindowsHosting) import AppKit
import CoreGraphics

public struct Angle: Equatable, Hashable, Sendable {
    public var radians: Double
    public var degrees: Double {
        get { radians * 180 / .pi }
        set { radians = newValue * .pi / 180 }
    }

    public init(radians: Double) { self.radians = radians }
    public init(degrees: Double) { self.init(radians: degrees * .pi / 180) }

    public static let zero = Angle(radians: 0)
    public static func radians(_ value: Double) -> Angle { Angle(radians: value) }
    public static func degrees(_ value: Double) -> Angle { Angle(degrees: value) }
}

public struct AngularGradient: View, ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let startAngle: Angle
    let endAngle: Angle

    public init(gradient: Gradient, center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: gradient, center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi))
    }

    public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(colors: colors), center: center, angle: angle)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(stops: stops), center: center, angle: angle)
    }

    public init(gradient: Gradient, center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.gradient = gradient
        self.center = center
        self.startAngle = startAngle
        self.endAngle = endAngle
    }

    public init(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.init(gradient: Gradient(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.init(gradient: Gradient(stops: stops), center: center, startAngle: startAngle, endAngle: endAngle)
    }

    public var body: Never { fatalError("AngularGradient is rendered by its host") }
}

public extension Shape {
    func fill(_ gradient: AngularGradient) -> AngularGradientPaint<Self> {
        AngularGradientPaint(shape: self, gradient: gradient, stroke: nil, inset: 0)
    }

    func stroke(_ gradient: AngularGradient, lineWidth: CGFloat = 1) -> AngularGradientPaint<Self> {
        stroke(gradient, style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(_ gradient: AngularGradient, style: StrokeStyle) -> AngularGradientPaint<Self> {
        AngularGradientPaint(shape: self, gradient: gradient, stroke: style, inset: 0)
    }

    func strokeBorder(_ gradient: AngularGradient, lineWidth: CGFloat = 1) -> AngularGradientPaint<Self> {
        strokeBorder(gradient, style: StrokeStyle(lineWidth: lineWidth))
    }

    func strokeBorder(_ gradient: AngularGradient, style: StrokeStyle) -> AngularGradientPaint<Self> {
        AngularGradientPaint(shape: self, gradient: gradient, stroke: style, inset: style.lineWidth / 2)
    }
}

public struct AngularGradientPaint<PaintedShape: Shape>: View {
    let shape: PaintedShape
    let gradient: AngularGradient
    let stroke: StrokeStyle?
    let inset: CGFloat

    public var body: Never { fatalError("AngularGradientPaint is rendered by its host") }
}

struct HostedAngularGradient: Equatable {
    let colors: [CGColor]
    let locations: [CGFloat]
    let center: CGPoint
    let start: Double
    let end: Double

    @MainActor init(_ gradient: AngularGradient) {
        let stops = gradient.gradient.stops.filter { $0.location.isFinite }.sorted { $0.location < $1.location }
        colors = stops.map { $0.color.native.cgColor }
        locations = stops.map { min(1, max(0, $0.location)) }
        center = CGPoint(x: gradient.center.x, y: 1 - gradient.center.y)
        start = gradient.startAngle.radians
        end = gradient.endAngle.radians
    }

    func configure(_ layer: CAGradientLayer) {
        layer.type = .conic
        layer.colors = colors
        layer.locations = locations.map { NSNumber(value: Double($0)) }
        layer.startPoint = center
        layer.setConicSweep(from: start, to: end)
    }
}
