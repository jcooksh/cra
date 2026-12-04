import Foundation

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

    public init(gray: CGFloat, alpha: CGFloat) {
        self.init(red: gray, green: gray, blue: gray, alpha: alpha)
    }

    public var components: [CGFloat]? { [red, green, blue, alpha] }

    public func copy(alpha: CGFloat) -> CGColor? {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func component(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
}

public enum CGLineCap: Equatable, Sendable { case butt, round, square }
public enum CGLineJoin: Equatable, Sendable { case miter, round, bevel }
public enum CGBlendMode: Equatable, Sendable { case normal, clear }
public enum CGPathDrawingMode: Equatable, Sendable { case fill, eoFill, stroke, fillStroke, eoFillStroke }

public struct CGClip: Sendable {
    public let path: CGPath
    public let fillRule: CGPathFillRule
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
}

public enum CGDrawingCommand: Sendable {
    /// The path and clip paths are in device coordinates. The transform still governs stroke geometry.
    case draw(path: CGPath, mode: CGPathDrawingMode, state: CGGraphicsState)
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

    public init(output: @escaping (CGDrawingCommand) -> Void) { self.output = output }

    public func saveGState() { savedStates.append(state) }

    public func restoreGState() {
        guard savedStates.count > (layers.last?.savedStateCount ?? 0) else { return }
        if let previous = savedStates.popLast() { state = previous }
    }

    public func concatenate(_ transform: CGAffineTransform) { state.transform = transform.concatenating(state.transform) }
    public func setAlpha(_ alpha: CGFloat) { state.alpha = min(1, max(0, alpha)) }
    public func setFillColor(_ color: CGColor) { state.fillColor = color }
    public func setStrokeColor(_ color: CGColor) { state.strokeColor = color }
    public func setLineWidth(_ width: CGFloat) { if width >= 0 { state.lineWidth = width } }
    public func setLineCap(_ cap: CGLineCap) { state.lineCap = cap }
    public func setLineJoin(_ join: CGLineJoin) { state.lineJoin = join }
    public func setBlendMode(_ mode: CGBlendMode) { state.blendMode = mode }

    public func addPath(_ newPath: CGPath) { path.addPath(newPath, transform: state.transform) }

    public func fillPath(using rule: CGPathFillRule = .winding) {
        drawPath(using: rule == .winding ? .fill : .eoFill)
    }

    public func strokePath() { drawPath(using: .stroke) }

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

    public func beginTransparencyLayer(auxiliaryInfo _: [String: Any]?) {
        layers.append(Layer(state: state, savedStateCount: savedStates.count))
        output(.beginTransparencyLayer(state: state))
        state.alpha = 1
        state.blendMode = .normal
    }

    public func endTransparencyLayer() {
        guard let layer = layers.popLast() else { return }
        state = layer.state
        savedStates.removeSubrange(layer.savedStateCount...)
        output(.endTransparencyLayer)
    }
}
