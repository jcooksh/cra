@_spi(WindowsDrawing) import AppKit
import CoreGraphics

public enum ColorScheme { case light, dark }

public struct Color: View {
    public enum RGBColorSpace { case sRGB }

    let native: NSColor

    public init(nsColor: NSColor) { native = nsColor }
    public init(_ color: NSColor) { native = color }

    public init(_ colorSpace: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) {
        native = NSColor(red: red, green: green, blue: blue, alpha: opacity)
    }

    public init(white: Double, opacity: Double = 1) {
        self.init(red: white, green: white, blue: white, opacity: opacity)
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

    public func opacity(_ opacity: Double) -> Color {
        Color(nsColor: native.multiplyingAlpha(by: max(0, min(1, opacity))))
    }

    public var body: Never { fatalError("Color is rendered by its host") }
}

public extension NSColor {
    init(_ color: Color) { self = color.native }
}

public struct Path {
    let native = CGMutablePath()

    public init() {}

    public mutating func move(to point: CGPoint) { native.move(to: point) }
    public mutating func addLine(to point: CGPoint) { native.addLine(to: point) }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) { native.addQuadCurve(to: point, control: control) }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        native.addCurve(to: point, control1: control1, control2: control2)
    }
    public mutating func closeSubpath() { native.closeSubpath() }
}

public protocol Shape: View {
    func path(in rect: CGRect) -> Path
}

public struct StrokeStyle {
    public var lineWidth: CGFloat
    public var lineCap: CGLineCap
    public var dash: [CGFloat]
    public var dashPhase: CGFloat

    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap = .butt, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.dash = dash
        self.dashPhase = dashPhase
    }
}

public extension Shape {
    var body: some View { fill(Color(nsColor: .labelColor)) }

    func fill(_ color: Color) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: color, strokeStyle: nil)
    }

    func stroke(_ color: Color, lineWidth: CGFloat = 1) -> ShapePaint<Self> {
        stroke(color, style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(_ color: Color, style: StrokeStyle) -> ShapePaint<Self> {
        ShapePaint(shape: self, fill: color, strokeStyle: style)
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
    let fill: Color
    let strokeStyle: StrokeStyle?
    var inset: CGFloat = 0

    public var body: Never { fatalError("ShapePaint is rendered by its host") }
}

public struct Rectangle: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let path = Path()
        path.native.addRect(rect)
        return path
    }
}

public struct Circle: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let path = Path()
        let side = min(rect.width, rect.height)
        path.native.addEllipse(in: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
        return path
    }
}

public struct Capsule: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) / 2).path(in: rect)
    }
}

public enum RoundedCornerStyle { case circular, continuous }

public struct RoundedRectangle: Shape {
    let cornerRadius: CGFloat
    let style: RoundedCornerStyle

    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {
        self.cornerRadius = cornerRadius
        self.style = style
    }

    public func path(in rect: CGRect) -> Path {
        let radius = max(0, min(cornerRadius, rect.width / 2, rect.height / 2))
        if radius == 0 { return Rectangle().path(in: rect) }
        let path = Path()
        if style == .circular {
            path.native.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            return path
        }
        // Longer tangents blend the corners gradually into the straight sides.
        let tangent = radius * 0.76
        let left = rect.minX, right = rect.maxX, top = rect.minY, bottom = rect.maxY
        path.native.move(to: CGPoint(x: left + radius, y: top))
        path.native.addLine(to: CGPoint(x: right - radius, y: top))
        path.native.addCurve(to: CGPoint(x: right, y: top + radius),
                             control1: CGPoint(x: right - radius + tangent, y: top),
                             control2: CGPoint(x: right, y: top + radius - tangent))
        path.native.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.native.addCurve(to: CGPoint(x: right - radius, y: bottom),
                             control1: CGPoint(x: right, y: bottom - radius + tangent),
                             control2: CGPoint(x: right - radius + tangent, y: bottom))
        path.native.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.native.addCurve(to: CGPoint(x: left, y: bottom - radius),
                             control1: CGPoint(x: left + radius - tangent, y: bottom),
                             control2: CGPoint(x: left, y: bottom - radius + tangent))
        path.native.addLine(to: CGPoint(x: left, y: top + radius))
        path.native.addCurve(to: CGPoint(x: left + radius, y: top),
                             control1: CGPoint(x: left, y: top + radius - tangent),
                             control2: CGPoint(x: left + radius - tangent, y: top))
        path.native.closeSubpath()
        return path
    }
}

struct HostedShape {
    let path: @MainActor (CGRect) -> Path
    enum Paint {
        case color(NSColor, strokeStyle: StrokeStyle?)
        case linearGradient(HostedLinearGradient)
    }

    let paint: Paint

    init(path: @escaping @MainActor (CGRect) -> Path, color: NSColor, strokeStyle: StrokeStyle? = nil) {
        self.path = path
        paint = .color(color, strokeStyle: strokeStyle)
    }

    init(path: @escaping @MainActor (CGRect) -> Path, gradient: HostedLinearGradient) {
        self.path = path
        paint = .linearGradient(gradient)
    }
}
