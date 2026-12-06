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

    public var body: some View {
        let stops = gradient.stops
        if stops.isEmpty {
            Color.clear
        } else {
            LinearGradient(stops: stops, startPoint: center, endPoint: UnitPoint(x: 1 - center.x, y: 1 - center.y))
        }
    }
}

public extension Shape {
    func fill(_ gradient: RadialGradient) -> RadialGradientFill<Self> {
        RadialGradientFill(shape: self, gradient: gradient)
    }
}

public struct RadialGradientFill<PaintedShape: Shape>: View {
    let shape: PaintedShape
    let gradient: RadialGradient

    public var body: some View {
        gradient.clipShape(shape)
    }
}
