import Foundation
import CoreGraphics

/// Device-independent sRGB color passed to the native painter.
public struct NSColor: Equatable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = Self.unit(red)
        self.green = Self.unit(green)
        self.blue = Self.unit(blue)
        self.alpha = Self.unit(alpha)
    }

    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: srgbRed, green: green, blue: blue, alpha: alpha)
    }

    public init(displayP3Red red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        func linear(_ value: CGFloat) -> CGFloat {
            let unit = Self.unit(value)
            return unit <= 0.04045 ? unit / 12.92 : pow((unit + 0.055) / 1.055, 2.4)
        }
        func gamma(_ value: CGFloat) -> CGFloat {
            let unit = Self.unit(value)
            return unit <= 0.0031308 ? 12.92 * unit : 1.055 * pow(unit, 1 / 2.4) - 0.055
        }
        let r = linear(red), g = linear(green), b = linear(blue)
        self.init(red: gamma(1.22494 * r - 0.22494 * g),
                  green: gamma(-0.04206 * r + 1.04206 * g),
                  blue: gamma(-0.01964 * r - 0.07864 * g + 1.09828 * b), alpha: alpha)
    }

    public init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    public init(cgColor: CGColor) { self.init(red: cgColor.red, green: cgColor.green, blue: cgColor.blue, alpha: cgColor.alpha) }
    public func setFill() { NSGraphicsContext.current?.cgContext.setFillColor(cgColor) }
    public func setStroke() { NSGraphicsContext.current?.cgContext.setStrokeColor(cgColor) }
    public func set() {
        setFill()
        setStroke()
    }

    public var cgColor: CGColor { CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public var alphaComponent: CGFloat { alpha }
    public static let clear = NSColor(white: 0, alpha: 0)
    public static let black = NSColor(white: 0, alpha: 1)
    public static let white = NSColor(white: 1, alpha: 1)

    public func withAlphaComponent(_ alpha: CGFloat) -> NSColor {
        NSColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func unit(_ component: CGFloat) -> CGFloat {
        component.isFinite ? min(1, max(0, component)) : 0
    }
}

open class CALayer {
    public enum CornerCurve { case circular, continuous }
    public var contents: Any? {
        didSet { refreshBitmap() }
    }
    public var contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if contentsCenter != oldValue { refreshBitmap() } }
    }
    public var contentsGravity: CALayerContentsGravity = .resize { didSet { invalidate() } }
    public var contentsScale: CGFloat = 1 { didSet { invalidate() } }
    private(set) var contentsBitmap: LayerBitmap?

    private func refreshBitmap() {
        contentsBitmap = LayerBitmap(contents, center: contentsCenter)
        invalidate()
    }

    public var backgroundColor: CGColor? { didSet { invalidate() } }
    public var borderColor: CGColor? { didSet { invalidate() } }
    public var borderWidth: CGFloat = 0 { didSet { invalidate() } }
    public var cornerRadius: CGFloat = 0 { didSet { invalidate() } }
    public var cornerCurve: CornerCurve = .circular { didSet { invalidate() } }
    public var masksToBounds = false { didSet { invalidate() } }
    private var modelBounds: CGRect = .zero
    private var modelPosition: CGPoint = .zero
    public var bounds: CGRect {
        get { modelBounds }
        set { modelBounds = newValue; frameTransition = nil; invalidate() }
    }
    public var position: CGPoint {
        get { modelPosition }
        set { modelPosition = newValue; frameTransition = nil; invalidate() }
    }
    public var anchorPoint = CGPoint(x: 0.5, y: 0.5) {
        didSet { frameTransition = nil; invalidate() }
    }
    public var frame: CGRect {
        get { Self.frame(position: position, size: bounds.size, anchor: anchorPoint) }
        set {
            let old = frame
            guard newValue != old else { return }
            let from = frameTransition?.value ?? old
            modelBounds.size = newValue.size
            modelPosition = CGPoint(x: newValue.minX + newValue.width * anchorPoint.x,
                                    y: newValue.minY + newValue.height * anchorPoint.y)
            frameTransition = CATransaction.animate(from: from, to: newValue,
                                                    interpolate: Self.move, redraw: { [weak self] in self?.invalidate() })
            invalidate()
        }
    }
    private var frameTransition: LayerTransition<CGRect>?

    var presentationFrame: CGRect {
        let state = presentationGeometry()
        return Self.frame(position: state.position, size: state.bounds.size, anchor: anchorPoint)
    }

    private func presentationGeometry() -> (position: CGPoint, bounds: CGRect) {
        var bounds = self.bounds
        var position = self.position
        if let transition = frameTransition?.value {
            bounds.size = transition.size
            position = CGPoint(x: transition.minX + transition.width * anchorPoint.x,
                               y: transition.minY + transition.height * anchorPoint.y)
        }
        if let width = animationValue(for: .width) { bounds.size.width = max(0, width) }
        if let x = animationValue(for: .positionX) { position.x = x }
        return (position, bounds)
    }

    private static func frame(position: CGPoint, size: CGSize, anchor: CGPoint) -> CGRect {
        CGRect(x: position.x - size.width * anchor.x, y: position.y - size.height * anchor.y,
               width: size.width, height: size.height)
    }

    private static func move(_ from: CGRect, _ to: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(x: from.minX + (to.minX - from.minX) * progress, y: from.minY + (to.minY - from.minY) * progress,
               width: from.width + (to.width - from.width) * progress, height: from.height + (to.height - from.height) * progress)
    }
    public var zPosition: CGFloat = 0 { didSet { invalidate() } }
    private var modelOpacity: Float = 1
    public var opacity: Float {
        get { modelOpacity }
        set {
            guard newValue != modelOpacity else { return }
            let from = opacityTransition?.value ?? modelOpacity
            modelOpacity = newValue
            opacityTransition = CATransaction.animate(from: from, to: newValue,
                interpolate: { $0 + ($1 - $0) * Float($2) }, redraw: { [weak self] in self?.invalidate() })
            invalidate()
        }
    }
    private var opacityTransition: LayerTransition<Float>?
    var presentationOpacity: Float {
        if let explicit = animationValue(for: .opacity) { return Float(explicit) }
        return opacityTransition?.value ?? opacity
    }

    private var animations: [LayerPlayback] = []

    private func animationValue(for property: LayerAnimationProperty) -> CGFloat? {
        animations.last { $0.property == property }?.value
    }

    public func add(_ animation: CAAnimation, forKey key: String?) {
        guard Thread.isMainThread, let rawProperty = animation.keyPath ?? key,
              let property = LayerAnimationProperty(rawValue: rawProperty) else { return }
        let current: CGFloat
        let model: CGFloat
        switch property {
        case .opacity: (current, model) = (CGFloat(presentationOpacity), CGFloat(opacity))
        case .width: (current, model) = (presentationGeometry().bounds.width, bounds.width)
        case .positionX: (current, model) = (presentationGeometry().position.x, position.x)
        }
        guard let player = LayerPlayback(animation, key: key, property: property, current: current, model: model) else { return }
        if let key { removeAnimation(forKey: key) }
        animations.append(player)
        player.schedule(redraw: { [weak self] in self?.invalidate() }) { [weak self, weak player] in
            self?.animations.removeAll { $0 === player }
        }
        invalidate()
    }

    public func removeAnimation(forKey key: String) {
        animations.removeAll { $0.key == key }
        invalidate()
    }

    public func removeAllAnimations() {
        animations.removeAll()
        frameTransition = nil
        opacityTransition = nil
        invalidate()
    }

    public func presentation() -> CALayer? {
        guard frameTransition != nil || opacityTransition != nil || !animations.isEmpty else { return nil }
        let layer = CALayer()
        let geometry = presentationGeometry()
        layer.modelBounds = geometry.bounds
        layer.modelPosition = geometry.position
        layer.anchorPoint = anchorPoint
        layer.modelOpacity = presentationOpacity
        return layer
    }

    public var isHidden = false { didSet { invalidate() } }
    public private(set) weak var superlayer: CALayer?
    public private(set) var sublayers: [CALayer] = []
    private weak var maskOwner: CALayer?
    private var maskingLayer: CALayer?
    public var mask: CALayer? {
        get { maskingLayer }
        set {
            if let newValue, !canAdopt(newValue) { return }
            maskingLayer?.maskOwner = nil
            newValue?.removeFromSuperlayer()
            newValue?.maskOwner?.mask = nil
            maskingLayer = newValue
            newValue?.maskOwner = self
            invalidate()
        }
    }

    var changed: (() -> Void)?

    public init() {}

    public func addSublayer(_ layer: CALayer) {
        guard canAdopt(layer) else { return }
        layer.removeFromSuperlayer()
        layer.maskOwner?.mask = nil
        layer.superlayer = self
        sublayers.append(layer)
        invalidate()
    }

    public func removeFromSuperlayer() {
        guard let parent = superlayer else { return }
        superlayer = nil
        parent.sublayers.removeAll { $0 === self }
        parent.invalidate()
    }

    private func canAdopt(_ layer: CALayer) -> Bool {
        var ancestor: CALayer? = self
        while let node = ancestor {
            if node === layer { return false }
            ancestor = node.superlayer ?? node.maskOwner
        }
        return true
    }

    func invalidate() {
        changed?()
        (superlayer ?? maskOwner)?.invalidate()
    }

    var orderedSublayers: [CALayer] {
        sublayers.enumerated().sorted { a, b in
            a.element.zPosition == b.element.zPosition ? a.offset < b.offset : a.element.zPosition < b.element.zPosition
        }.map(\.element)
    }
}

public final class CAShapeLayer: CALayer {
    public var path: CGPath? { didSet { invalidate() } }
    public var fillColor: CGColor? = NSColor.black.cgColor { didSet { invalidate() } }
    public var strokeColor: CGColor? { didSet { invalidate() } }
    public var fillRule: CGPathFillRule = .winding { didSet { invalidate() } }
    public var lineWidth: CGFloat = 1 { didSet { invalidate() } }
}

public struct NSViewLayerSnapshot {
    public let rect: NSRect
    public let clip: NSRect
    public let fill: NSColor?
    public let border: NSColor?
    public let borderWidth: CGFloat
    public let cornerRadius: CGFloat
    public let opacity: CGFloat
}

public final class NSAnimationContext {
    private static let threadKey = "Cra.AppKit.animation"
    public var duration: TimeInterval = 0.25
    public var timingFunction: CAMediaTimingFunction?

    static var active: NSAnimationContext? {
        Thread.current.threadDictionary[threadKey] as? NSAnimationContext
    }

    public static func runAnimationGroup(_ changes: (NSAnimationContext) -> Void) {
        let previous = active
        let context = NSAnimationContext()
        Thread.current.threadDictionary[threadKey] = context
        defer {
            if let previous { Thread.current.threadDictionary[threadKey] = previous }
            else { Thread.current.threadDictionary.removeObject(forKey: threadKey) }
        }
        changes(context)
    }
}

public final class NSViewAnimator {
    private weak var view: NSView?
    init(_ view: NSView) { self.view = view }

    public var alphaValue: CGFloat {
        get { view?.alphaValue ?? 0 }
        set {
            let context = NSAnimationContext.active
            view?.setAlpha(newValue, duration: context?.duration ?? 0, timing: context?.timingFunction)
        }
    }
}
