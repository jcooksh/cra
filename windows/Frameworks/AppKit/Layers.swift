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
    public var backgroundColor: CGColor? { didSet { invalidate() } }
    public var borderColor: CGColor? { didSet { invalidate() } }
    public var borderWidth: CGFloat = 0 { didSet { invalidate() } }
    public var cornerRadius: CGFloat = 0 { didSet { invalidate() } }
    public var cornerCurve: CornerCurve = .circular { didSet { invalidate() } }
    public var masksToBounds = false { didSet { invalidate() } }
    public var frame: CGRect = .zero {
        didSet {
            guard frame != oldValue else { return }
            let from = frameTransition?.value ?? oldValue
            frameTransition = CATransaction.animate(from: from, to: frame,
                                                    interpolate: Self.move, redraw: { [weak self] in self?.invalidate() })
            invalidate()
        }
    }
    private var frameTransition: LayerTransition<CGRect>?
    var presentationFrame: CGRect { frameTransition?.value ?? frame }

    private static func move(_ from: CGRect, _ to: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(x: from.minX + (to.minX - from.minX) * progress, y: from.minY + (to.minY - from.minY) * progress,
               width: from.width + (to.width - from.width) * progress, height: from.height + (to.height - from.height) * progress)
    }
    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var zPosition: CGFloat = 0 { didSet { invalidate() } }
    public var opacity: Float = 1 {
        didSet {
            guard opacity != oldValue else { return }
            let from = opacityTransition?.value ?? oldValue
            opacityTransition = CATransaction.animate(from: from, to: opacity,
                interpolate: { $0 + ($1 - $0) * Float($2) }, redraw: { [weak self] in self?.invalidate() })
            invalidate()
        }
    }
    private var opacityTransition: LayerTransition<Float>?
    var presentationOpacity: Float { opacityTransition?.value ?? opacity }

    public func removeAllAnimations() {
        frameTransition = nil
        opacityTransition = nil
        invalidate()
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
