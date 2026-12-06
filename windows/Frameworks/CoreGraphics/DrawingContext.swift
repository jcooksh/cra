import Foundation

public enum CGColorSpaceModel: Int32, Equatable, Sendable {
    case unknown = -1
    case monochrome = 0
    case rgb = 1
    case cmyk = 2
    case lab = 3
    case deviceN = 4
    case indexed = 5
    case pattern = 6
}

public struct CGColorSpace: Equatable, Sendable {
    public static let sRGB = "kCGColorSpaceSRGB"
    public static let displayP3 = "kCGColorSpaceDisplayP3"
    public static let extendedSRGB = "kCGColorSpaceExtendedSRGB"
    public static let linearSRGB = "kCGColorSpaceLinearSRGB"
    public static let extendedLinearSRGB = "kCGColorSpaceExtendedLinearSRGB"
    public static let extendedDisplayP3 = "kCGColorSpaceExtendedDisplayP3"
    public static let genericRGBLinear = "kCGColorSpaceGenericRGBLinear"
    public static let genericGrayGamma2_2 = "kCGColorSpaceGenericGrayGamma2_2"
    public let name: String

    private static let supportedRGBNames: Set<String> = [
        sRGB, displayP3, extendedSRGB, linearSRGB, extendedLinearSRGB, extendedDisplayP3, genericRGBLinear,
    ]

    public var model: CGColorSpaceModel {
        name == Self.genericGrayGamma2_2 ? .monochrome : .rgb
    }

    var isSupportedRGB: Bool { Self.supportedRGBNames.contains(name) }

    public init?(name: String) {
        guard Self.supportedRGBNames.contains(name) || name == Self.genericGrayGamma2_2 else { return nil }
        self.init(supportedName: name)
    }

    fileprivate init(supportedName: String) { name = supportedName }
}

public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace(supportedName: CGColorSpace.sRGB) }
public func CGColorSpaceCreateDeviceGray() -> CGColorSpace { CGColorSpace(supportedName: CGColorSpace.genericGrayGamma2_2) }

public enum CGColorRenderingIntent { case defaultIntent }

public struct CGColor: Equatable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = Self.component(red)
        self.green = Self.component(green)
        self.blue = Self.component(blue)
        self.alpha = Self.component(alpha)
    }

    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: srgbRed, green: green, blue: blue, alpha: alpha)
    }

    public init(gray: CGFloat, alpha: CGFloat) {
        self.init(red: gray, green: gray, blue: gray, alpha: alpha)
    }

    public static let clear = CGColor(gray: 0, alpha: 0)
    public static let white = CGColor(gray: 1, alpha: 1)
    public static let black = CGColor(gray: 0, alpha: 1)

    public var components: [CGFloat]? { [red, green, blue, alpha] }

    public func copy(alpha: CGFloat) -> CGColor? {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public func converted(to space: CGColorSpace, intent _: CGColorRenderingIntent,
                          options _: [String: Any]?) -> CGColor? {
        space.isSupportedRGB ? self : nil
    }

    private static func component(_ value: CGFloat) -> CGFloat { value.isFinite ? min(1, max(0, value)) : 0 }
}

public enum CGLineCap: Equatable, Sendable { case butt, round, square }
public enum CGLineJoin: Equatable, Sendable { case miter, round, bevel }
public enum CGBlendMode: Equatable, Sendable { case normal, clear }
public enum CGInterpolationQuality: Int32, Sendable { case `default`, none, low, medium, high }
public enum CGPathDrawingMode: Equatable, Sendable { case fill, eoFill, stroke, fillStroke, eoFillStroke }

public struct CGClip: Sendable {
    public let path: CGPath
    public let fillRule: CGPathFillRule
}

struct CGShadow: Sendable {
    let offset: CGSize
    let blur: CGFloat
    let color: CGColor
    var projectsSourceOnly = false
}

public struct CGGraphicsState: Sendable {
    public fileprivate(set) var transform = CGAffineTransform.identity
    public fileprivate(set) var alpha: CGFloat = 1
    public fileprivate(set) var fillColor = CGColor(gray: 0, alpha: 1)
    public fileprivate(set) var strokeColor = CGColor(gray: 0, alpha: 1)
    public fileprivate(set) var lineWidth: CGFloat = 1
    public fileprivate(set) var lineCap = CGLineCap.butt
    public fileprivate(set) var lineJoin = CGLineJoin.miter
    public fileprivate(set) var blendMode = CGBlendMode.normal
    public fileprivate(set) var clips: [CGClip] = []
    public fileprivate(set) var interpolationQuality = CGInterpolationQuality.default
    fileprivate(set) var shadow: CGShadow?
}

public enum CGDrawingCommand: Sendable {
    /// The path and clip paths are in device coordinates. The transform still governs stroke geometry.
    case draw(path: CGPath, mode: CGPathDrawingMode, state: CGGraphicsState)
    case bitmapBGRA(Data, pixelWidth: Int, pixelHeight: Int, destination: CGRect, state: CGGraphicsState)
    /// A separate compositing surface whose result is blended with the captured state.
    case beginTransparencyLayer(state: CGGraphicsState)
    case endTransparencyLayer
}

/// Builds graphics-state-aware drawing commands for a native graphics backend.
public final class CGContext {
    private struct Layer {
        let state: CGGraphicsState
        let savedStateCount: Int
    }

    private let output: (CGDrawingCommand) -> Void
    private var state = CGGraphicsState()
    private var savedStates: [CGGraphicsState] = []
    private var layers: [Layer] = []
    private var path = CGMutablePath()
    public var textPosition: CGPoint = .zero
    public var textMatrix: CGAffineTransform = .identity

    public init(output: @escaping (CGDrawingCommand) -> Void) { self.output = output }

    #if os(Windows)
    private var bitmap: WindowsBitmapContext?
    private(set) var compositesInDeviceColorSpace = false

    /// Uses the encoded device channels for the final window composite for this draw pass.
    @_spi(WindowsDrawing)
    public func compositeInDeviceColorSpace() { compositesInDeviceColorSpace = true }

    public convenience init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int,
                             bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) {
        guard let bitmap = WindowsBitmapContext(data: data, width: width, height: height, bitsPerComponent: bitsPerComponent,
                                                bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmapInfo) else { return nil }
        self.init(bitmap: bitmap)
    }

    private convenience init(bitmap: WindowsBitmapContext) {
        self.init(output: bitmap.consume)
        self.bitmap = bitmap
        // Quartz starts in lower-left user coordinates. The native surface is top-down.
        concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(bitmap.height)))
    }

    /// Shares pixel storage with a fresh graphics state.
    @_spi(WindowsDrawing) public func bitmapDrawingContext() -> CGContext? {
        bitmap.map(CGContext.init(bitmap:))
    }

    public func makeImage() -> CGImage? { bitmap?.makeImage() }

    public var data: UnsafeMutableRawPointer? { bitmap?.data }
    public var width: Int { bitmap?.width ?? 0 }
    public var height: Int { bitmap?.height ?? 0 }
    public var bytesPerRow: Int { bitmap?.bytesPerRow ?? 0 }
    #endif

    public func saveGState() { savedStates.append(state) }

    public func restoreGState() {
        guard savedStates.count > (layers.last?.savedStateCount ?? 0) else { return }
        if let previous = savedStates.popLast() { state = previous }
    }

    public var ctm: CGAffineTransform { state.transform }

    public func concatenate(_ transform: CGAffineTransform) { state.transform = transform.concatenating(state.transform) }
    public func translateBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(translationX: x, y: y)) }
    public func scaleBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(scaleX: x, y: y)) }
    public func rotate(by angle: CGFloat) { concatenate(CGAffineTransform(rotationAngle: angle)) }
    public var interpolationQuality: CGInterpolationQuality {
        get { state.interpolationQuality }
        set { state.interpolationQuality = newValue }
    }

    public func setAlpha(_ alpha: CGFloat) { state.alpha = alpha.isFinite ? min(1, max(0, alpha)) : 0 }
    public func setShadow(offset: CGSize, blur: CGFloat) {
        setShadow(offset: offset, blur: blur, color: CGColor(gray: 0, alpha: 1.0 / 3.0))
    }

    public func setShadow(offset: CGSize, blur: CGFloat, color: CGColor?) {
        guard let color, color.alpha > 0, offset.width.isFinite, offset.height.isFinite, blur.isFinite else {
            state.shadow = nil
            return
        }
        // Quartz shadow offsets stay in base space when the CTM changes. The
        // native raster is top-down, so a positive Quartz Y goes up.
        state.shadow = CGShadow(offset: CGSize(width: offset.width, height: -offset.height),
                                blur: max(0, blur), color: color)
    }

    /// Projects the next draw's coverage without also painting the source.
    /// The caller supplies a local-to-device offset and Gaussian standard deviation.
    @_spi(WindowsDrawing)
    public func projectShadow(offset: CGSize, blur: CGFloat, color: CGColor) {
        guard offset.width.isFinite, offset.height.isFinite, blur.isFinite else { return }
        state.shadow = CGShadow(offset: offset, blur: max(0, blur), color: color, projectsSourceOnly: true)
    }

    public func setFillColor(_ color: CGColor) { state.fillColor = color }
    public func setFillColor(gray: CGFloat, alpha: CGFloat) { state.fillColor = CGColor(gray: gray, alpha: alpha) }
    public func setFillColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        state.fillColor = CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
    public func setStrokeColor(_ color: CGColor) { state.strokeColor = color }
    public func setStrokeColor(gray: CGFloat, alpha: CGFloat) { state.strokeColor = CGColor(gray: gray, alpha: alpha) }
    public func setStrokeColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        state.strokeColor = CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
    public func setLineWidth(_ width: CGFloat) { if width.isFinite, width >= 0 { state.lineWidth = width } }
    public func setLineCap(_ cap: CGLineCap) { state.lineCap = cap }
    public func setLineJoin(_ join: CGLineJoin) { state.lineJoin = join }
    public func setBlendMode(_ mode: CGBlendMode) { state.blendMode = mode }

    public func beginPath() { path = CGMutablePath() }
    public func addPath(_ newPath: CGPath) { path.addPath(newPath, transform: state.transform) }
    public func move(to point: CGPoint) { path.move(to: point, transform: state.transform) }
    public func addLine(to point: CGPoint) { path.addLine(to: point, transform: state.transform) }
    public func addLines(between points: [CGPoint]) { path.addLines(between: points, transform: state.transform) }
    public func addQuadCurve(to end: CGPoint, control: CGPoint) {
        path.addQuadCurve(to: end, control: control, transform: state.transform)
    }
    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint) {
        path.addCurve(to: end, control1: control1, control2: control2, transform: state.transform)
    }
    public func addRect(_ rect: CGRect) { path.addRect(rect, transform: state.transform) }
    public func addEllipse(in rect: CGRect) { path.addEllipse(in: rect, transform: state.transform) }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle,
                    clockwise: clockwise, transform: state.transform)
    }
    public func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) {
        path.addArc(tangent1End: tangent1End, tangent2End: tangent2End, radius: radius, transform: state.transform)
    }
    public func closePath() { path.closeSubpath() }

    public func fillPath(using rule: CGPathFillRule = .winding) {
        drawPath(using: rule == .winding ? .fill : .eoFill)
    }

    public func strokePath() { drawPath(using: .stroke) }

    public func fill(_ rect: CGRect) {
        var transform = state.transform
        let rectPath = CGPath(rect: rect, transform: &transform)
        output(.draw(path: rectPath, mode: .fill, state: state))
    }

    public func stroke(_ rect: CGRect) {
        var transform = state.transform
        let rectPath = CGPath(rect: rect, transform: &transform)
        output(.draw(path: rectPath, mode: .stroke, state: state))
    }

    public func clear(_ rect: CGRect) {
        saveGState()
        setBlendMode(.clear)
        fill(rect)
        restoreGState()
    }

    public func fillEllipse(in rect: CGRect) {
        draw(CGPath(ellipseIn: rect, transform: nil), using: .fill)
    }

    public func strokeEllipse(in rect: CGRect) {
        draw(CGPath(ellipseIn: rect, transform: nil), using: .stroke)
    }

    /// Draw an independent shape without consuming the CGContext's current path.
    public func draw(_ shape: CGPath, using mode: CGPathDrawingMode) {
        var transform = state.transform
        guard !shape.isEmpty, let devicePath = shape.copy(using: &transform) else { return }
        output(.draw(path: devicePath, mode: mode, state: state))
    }

    #if os(Windows)
    public func draw(_ image: CGImage, in rect: CGRect) {
        drawWindowsBGRA(image.windowsBGRA, width: image.width, height: image.height, in: rect)
    }
    #endif

    /// Paint premultiplied top-down BGRA pixels into a rectangle in user space.
    public func drawWindowsBGRA(_ pixels: Data, width: Int, height: Int, in rect: CGRect) {
        guard width > 0, height > 0, width <= 16_777_216 / height,
              pixels.count == width * height * 4, !rect.isEmpty,
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return }
        output(.bitmapBGRA(pixels, pixelWidth: width, pixelHeight: height, destination: rect, state: state))
    }

    public func drawPath(using mode: CGPathDrawingMode) {
        if let snapshot = path.copy(), !snapshot.isEmpty {
            output(.draw(path: snapshot, mode: mode, state: state))
        }
        path = CGMutablePath()
    }

    public func clip(using rule: CGPathFillRule = .winding) {
        if let snapshot = path.copy() { state.clips.append(CGClip(path: snapshot, fillRule: rule)) }
        path = CGMutablePath()
    }

    public func clip(to shape: CGPath, using rule: CGPathFillRule = .winding) {
        var transform = state.transform
        if let devicePath = shape.copy(using: &transform) {
            state.clips.append(CGClip(path: devicePath, fillRule: rule))
        }
    }

    public func clip(to rect: CGRect) {
        var transform = state.transform
        state.clips.append(CGClip(path: CGPath(rect: rect, transform: &transform), fillRule: .winding))
    }

    public func beginTransparencyLayer(auxiliaryInfo _: [String: Any]?) {
        layers.append(Layer(state: state, savedStateCount: savedStates.count))
        output(.beginTransparencyLayer(state: state))
        state.alpha = 1
        state.blendMode = .normal
    }

    public func beginTransparencyLayer(in rect: CGRect, auxiliaryInfo info: [String: Any]?) {
        beginTransparencyLayer(auxiliaryInfo: info)
        clip(to: rect)
    }

    public func endTransparencyLayer() {
        guard let layer = layers.popLast() else { return }
        state = layer.state
        savedStates.removeSubrange(layer.savedStateCount...)
        output(.endTransparencyLayer)
    }
}
