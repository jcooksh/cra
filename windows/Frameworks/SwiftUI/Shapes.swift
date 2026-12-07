@_spi(WindowsDrawing) import AppKit
import CoreGraphics

public protocol ShapeStyle {}

public struct BackgroundStyle: ShapeStyle, Equatable, Sendable {
    public init() {}
}

public struct Material: ShapeStyle, Equatable, Sendable {
    let nativeColor: NSColor
}

public struct ImagePaint: ShapeStyle {
    public var image: Image
    public var sourceRect: CGRect
    public var scale: CGFloat

    public init(image: Image, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) {
        self.image = image
        self.sourceRect = sourceRect
        self.scale = scale
    }
}

public extension ShapeStyle where Self == BackgroundStyle {
    static var background: BackgroundStyle { BackgroundStyle() }
}

public extension ShapeStyle where Self == Material {
    static var ultraThinMaterial: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.65)) }
    static var thinMaterial: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.75)) }
    static var regularMaterial: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.85)) }
    static var thickMaterial: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.92)) }
    static var ultraThickMaterial: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.96)) }
    static var bar: Material { Material(nativeColor: NSColor.windowBackgroundColor.multiplyingAlpha(by: 0.85)) }
}

public extension ShapeStyle where Self == HierarchicalShapeStyle {
    static var primary: HierarchicalShapeStyle { HierarchicalShapeStyle(.primary) }
    static var secondary: HierarchicalShapeStyle { HierarchicalShapeStyle(.secondary) }
    static var tertiary: HierarchicalShapeStyle { HierarchicalShapeStyle(.tertiary) }
}

public enum ColorScheme: Equatable, Hashable, Sendable { case light, dark }

public struct Color: View, Equatable, Sendable, ShapeStyle {
    public enum RGBColorSpace: Equatable, Sendable { case sRGB, sRGBLinear, displayP3 }

    let native: NSColor

    public init(nsColor: NSColor) { native = nsColor }
    public init(_ color: NSColor) { native = color }

    public init(_ colorSpace: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) {
        if colorSpace == .displayP3 {
            native = NSColor(displayP3Red: red, green: green, blue: blue, alpha: opacity)
        } else {
            native = NSColor(red: red, green: green, blue: blue, alpha: opacity)
        }
    }

    public init(_ colorSpace: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) {
        self.init(colorSpace, red: white, green: white, blue: white, opacity: opacity)
    }

    public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {
        native = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: opacity)
    }

    public static var white: Color { Color(red: 1, green: 1, blue: 1) }
    public static var black: Color { Color(red: 0, green: 0, blue: 0) }
    public static var clear: Color { Color(red: 0, green: 0, blue: 0, opacity: 0) }

    public static let primary = Color(nsColor: .labelColor)
    public static let secondary = Color(nsColor: .secondaryLabelColor)
    public static let accentColor = Color(nsColor: .controlAccentColor)
    public static let gray = Color(nsColor: .gray)
    public static let green = Color(nsColor: .systemGreen)
    public static let orange = Color(nsColor: .systemOrange)
    public static let red = Color(nsColor: .systemRed)
    public static let yellow = Color(nsColor: .systemYellow)
    public static let purple = Color(nsColor: .systemPurple)
    public static let teal = Color(nsColor: .systemTeal)
    public static let blue = Color(red: 0.0, green: 0.478, blue: 1.0)
    public static let pink = Color(red: 1.0, green: 0.176, blue: 0.333)
    public static let cyan = Color(red: 0.196, green: 0.678, blue: 0.902)
    public static let indigo = Color(red: 0.345, green: 0.337, blue: 0.839)
    public static let mint = Color(red: 0.0, green: 0.78, blue: 0.745)
    public static let brown = Color(red: 0.635, green: 0.518, blue: 0.369)

    public func opacity(_ opacity: Double) -> Color {
        Color(nsColor: native.multiplyingAlpha(by: max(0, min(1, opacity))))
    }

    public nonisolated static func == (lhs: Color, rhs: Color) -> Bool {
        lhs.native == rhs.native
    }

    public var body: Never { fatalError("Color is rendered by its host") }
}

public extension NSColor {
    init(_ color: Color) { self = color.native }
}

public struct Path: Shape {
    let native: CGMutablePath

    public init() { native = CGMutablePath() }

    init(native: CGMutablePath) { self.native = native }

    public init(_ build: (inout Self) -> Void) {
        native = CGMutablePath()
        build(&self)
    }

    public init(_ rect: CGRect) {
        native = CGMutablePath()
        native.addRect(rect)
    }

    public init(ellipseIn rect: CGRect) {
        native = CGMutablePath()
        native.addEllipse(in: rect)
    }

    public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: style).path(in: rect)
        native = shape.native
    }

    public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .circular) {
        native = CGMutablePath()
        let rx = max(0, min(cornerSize.width, rect.width / 2))
        let ry = max(0, min(cornerSize.height, rect.height / 2))
        native.addRoundedRect(in: rect, cornerWidth: rx, cornerHeight: ry)
    }

    public func path(in rect: CGRect) -> Path { self }

    public mutating func move(to point: CGPoint) { native.move(to: point) }
    public mutating func addLine(to point: CGPoint) { native.addLine(to: point) }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) { native.addQuadCurve(to: point, control: control) }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        native.addCurve(to: point, control1: control1, control2: control2)
    }
    public mutating func addRect(_ rect: CGRect, transform: CGAffineTransform = .identity) {
        native.addRect(rect, transform: transform)
    }
    public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .circular,
                                        transform: CGAffineTransform = .identity) {
        let rx = max(0, min(cornerSize.width, rect.width / 2))
        let ry = max(0, min(cornerSize.height, rect.height / 2))
        native.addRoundedRect(in: rect, cornerWidth: rx, cornerHeight: ry, transform: transform)
    }
    public mutating func addEllipse(in rect: CGRect, transform: CGAffineTransform = .identity) {
        native.addEllipse(in: rect, transform: transform)
    }
    public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle,
                                clockwise: Bool, transform: CGAffineTransform = .identity) {
        native.addArc(center: center, radius: radius, startAngle: startAngle.radians,
                      endAngle: endAngle.radians, clockwise: clockwise, transform: transform)
    }
    public mutating func addPath(_ path: Path, transform: CGAffineTransform = .identity) {
        native.addPath(path.native, transform: transform)
    }
    public mutating func closeSubpath() { native.closeSubpath() }

    public func applying(_ transform: CGAffineTransform) -> Path {
        let copy = CGMutablePath()
        copy.addPath(native, transform: transform)
        return Path(native: copy)
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Path {
        applying(CGAffineTransform(translationX: dx, y: dy))
    }
}

public protocol Shape: View {
    func path(in rect: CGRect) -> Path
}

public protocol InsettableShape: Shape {
    associatedtype InsetShape: InsettableShape
    func inset(by amount: CGFloat) -> Self.InsetShape
}

public struct InsetShape<Base: Shape>: InsettableShape {
    let base: Base
    let insetAmount: CGFloat

    public func path(in rect: CGRect) -> Path {
        base.path(in: rect.insetBy(dx: insetAmount, dy: insetAmount))
    }

    public func inset(by amount: CGFloat) -> InsetShape<Base> {
        InsetShape(base: base, insetAmount: insetAmount + amount)
    }
}

public struct StrokeStyle: Equatable, Sendable {
    public var lineWidth: CGFloat
    public var lineCap: CGLineCap
    public var lineJoin: CGLineJoin
    public var miterLimit: CGFloat
    public var dash: [CGFloat]
    public var dashPhase: CGFloat

    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, lineJoin: CGLineJoin = .miter,
                miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.dash = dash
        self.dashPhase = dashPhase
    }
}

public extension Shape {
    var body: some View { fill() }

    func fill() -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: nil, strokeStyle: nil)
    }

    func fill(_ color: Color) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: color, strokeStyle: nil)
    }

    func fill(_ material: Material) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: Color(nsColor: material.nativeColor), strokeStyle: nil)
    }

    func fill(_ paint: ImagePaint) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: .clear, strokeStyle: nil)
    }

    func stroke(lineWidth: CGFloat = 1) -> ShapePaint<Self> {
        stroke(style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(style: StrokeStyle) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: nil, strokeStyle: style)
    }

    func stroke(_ color: Color, lineWidth: CGFloat = 1) -> ShapePaint<Self> {
        stroke(color, style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(_ color: Color, style: StrokeStyle) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: color, strokeStyle: style)
    }

    func strokeBorder(lineWidth: CGFloat = 1) -> ShapePaint<Self> {
        strokeBorder(style: StrokeStyle(lineWidth: lineWidth))
    }

    func strokeBorder(style: StrokeStyle) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: nil, strokeStyle: style, inset: style.lineWidth / 2)
    }

    func strokeBorder(_ color: Color, lineWidth: CGFloat = 1) -> ShapePaint<Self> {
        strokeBorder(color, style: StrokeStyle(lineWidth: lineWidth))
    }

    func strokeBorder(_ color: Color, style: StrokeStyle) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: color, strokeStyle: style, inset: style.lineWidth / 2)
    }
}

public struct ShapePaint<PaintedShape: Shape>: View {
    let shape: PaintedShape
    let fill: Color?
    let strokeStyle: StrokeStyle?
    var inset: CGFloat = 0

    public var body: Never { fatalError("ShapePaint is rendered by its host") }
}

public struct Rectangle: InsettableShape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let path = Path()
        path.native.addRect(rect)
        return path
    }

    public func inset(by amount: CGFloat) -> InsetShape<Rectangle> {
        InsetShape(base: self, insetAmount: amount)
    }
}

public struct Circle: InsettableShape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let path = Path()
        let side = min(rect.width, rect.height)
        path.native.addEllipse(in: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
        return path
    }

    public func inset(by amount: CGFloat) -> InsetShape<Circle> {
        InsetShape(base: self, insetAmount: amount)
    }
}

public struct Ellipse: InsettableShape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let path = Path()
        path.native.addEllipse(in: rect)
        return path
    }

    public func inset(by amount: CGFloat) -> InsetShape<Ellipse> {
        InsetShape(base: self, insetAmount: amount)
    }
}

public struct Capsule: InsettableShape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) / 2).path(in: rect)
    }

    public func inset(by amount: CGFloat) -> InsetShape<Capsule> {
        InsetShape(base: self, insetAmount: amount)
    }
}

public enum RoundedCornerStyle: Equatable, Sendable { case circular, continuous }

public struct RoundedRectangle: InsettableShape {
    let cornerRadius: CGFloat
    let style: RoundedCornerStyle

    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {
        self.cornerRadius = cornerRadius
        self.style = style
    }

    public func path(in rect: CGRect) -> Path {
        let radius = max(0, min(cornerRadius, rect.width / 2, rect.height / 2))
        if radius == 0 { return Rectangle().path(in: rect) }
        if style == .circular {
            let path = Path()
            path.native.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            return path
        }
        return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius,
                                      bottomTrailingRadius: radius, topTrailingRadius: radius, style: style).path(in: rect)
    }

    public func inset(by amount: CGFloat) -> InsetShape<RoundedRectangle> {
        InsetShape(base: self, insetAmount: amount)
    }
}

enum HostedGradient: Equatable {
    case linear(HostedLinearGradient)
    case radial(HostedRadialGradient)
    case angular(HostedAngularGradient)

    func configure(_ layer: CAGradientLayer, size: CGSize) {
        switch self {
        case .linear(let gradient): gradient.configure(layer)
        case .radial(let gradient): gradient.configure(layer, size: size)
        case .angular(let gradient): gradient.configure(layer)
        }
    }
}

struct HostedShape {
    let path: @MainActor (CGRect) -> Path
    enum Paint {
        case color(NSColor, strokeStyle: StrokeStyle?)
        case gradient(HostedGradient, strokeStyle: StrokeStyle?)
    }

    let paint: Paint

    init(path: @escaping @MainActor (CGRect) -> Path, color: NSColor, strokeStyle: StrokeStyle? = nil) {
        self.path = path
        paint = .color(color, strokeStyle: strokeStyle)
    }

    init(path: @escaping @MainActor (CGRect) -> Path, gradient: HostedGradient, strokeStyle: StrokeStyle? = nil) {
        self.path = path
        paint = .gradient(gradient, strokeStyle: strokeStyle)
    }
}
