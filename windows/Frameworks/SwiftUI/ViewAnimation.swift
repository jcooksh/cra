@_spi(WindowsHosting) import AppKit
import Foundation

public struct Animation: Sendable {
    let duration: TimeInterval
    let timing: CAMediaTimingFunction
    var delayTime: TimeInterval = 0
    var repeats = false
    var autoreverses = false

    public static let `default` = Animation(duration: 0.35, timing: CAMediaTimingFunction(name: .default))
    public static let linear = linear(duration: 0.35)
    public static let easeIn = easeIn(duration: 0.35)
    public static let easeOut = easeOut(duration: 0.35)
    public static let easeInOut = easeInOut(duration: 0.35)
    public static let spring = spring()
    public static let smooth = smooth()
    public static let snappy = snappy()

    public static func linear(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: CAMediaTimingFunction(name: .linear))
    }

    public static func easeIn(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: CAMediaTimingFunction(name: .easeIn))
    }

    public static func easeOut(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: CAMediaTimingFunction(name: .easeOut))
    }

    public static func easeInOut(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: CAMediaTimingFunction(name: .easeInEaseOut))
    }

    public static func timingCurve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double,
                                   duration: TimeInterval = 0.35) -> Animation {
        guard [x1, y1, x2, y2].allSatisfy(\.isFinite) else { return easeInOut(duration: duration) }
        return Animation(duration: duration, timing: CAMediaTimingFunction(controlPoints: Float(min(1, max(0, x1))),
                                            Float(y1), Float(min(1, max(0, x2))), Float(y2)))
    }

    public static func spring(response: Double = 0.55, dampingFraction: Double = 0.825,
                              blendDuration: Double = 0) -> Animation {
        spring(response: response, dampingFraction: dampingFraction, playbackDuration: nil)
    }

    public static func interpolatingSpring(duration: TimeInterval = 0.5, bounce: Double = 0,
                                           initialVelocity: Double = 0) -> Animation {
        spring(duration: duration, bounce: bounce)
    }

    public static func interpolatingSpring(mass: Double = 1.0, stiffness: Double, damping: Double,
                                           initialVelocity: Double = 0) -> Animation {
        guard stiffness.isFinite, stiffness > 0, damping.isFinite, damping >= 0, mass.isFinite, mass > 0 else {
            return easeInOut(duration: 0)
        }
        let response = 2 * Double.pi * sqrt(mass / stiffness)
        let dampingFraction = damping / (2 * sqrt(stiffness * mass))
        return spring(response: response, dampingFraction: max(0.05, dampingFraction), playbackDuration: nil)
    }

    private static func spring(response: Double, dampingFraction: Double, playbackDuration: TimeInterval?) -> Animation {
        guard response.isFinite, response > 0, dampingFraction.isFinite, dampingFraction > 0 else {
            return easeInOut(duration: 0)
        }
        let frequency = 2 * Double.pi / response
        let spring = CASpringAnimation()
        spring.stiffness = frequency * frequency
        spring.damping = 2 * frequency * dampingFraction
        let settling = spring.settlingDuration
        return Animation(duration: playbackDuration ?? settling,
                         timing: spring.timingFunction(duration: settling) ?? CAMediaTimingFunction(name: .easeOut))
    }

    public static func spring(duration: TimeInterval, bounce: Double = 0) -> Animation {
        spring(response: duration, dampingFraction: 1 - min(0.99, max(-1, bounce)), playbackDuration: duration)
    }

    public static func smooth(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation {
        spring(duration: duration, bounce: extraBounce)
    }

    public static func snappy(duration: TimeInterval = 0.5, extraBounce: Double = 0) -> Animation {
        spring(duration: duration, bounce: 0.15 + extraBounce)
    }

    public func delay(_ delay: TimeInterval) -> Animation {
        var result = self
        if delay.isFinite { result.delayTime = max(0, delayTime + delay) }
        return result
    }

    public func repeatForever(autoreverses: Bool = true) -> Animation {
        var result = self
        result.repeats = true
        result.autoreverses = autoreverses
        return result
    }

    func canPlay(in view: NSView) -> Bool {
        duration.isFinite && duration > 0 && view.window?.isVisible == true &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    func animateView(_ view: NSView, _ change: (NSViewAnimator) -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            context.animationDelay = delayTime
            context.repeatsAnimation = repeats
            context.autoreversesAnimation = autoreverses
            change(view.animator())
        }
    }
}

struct HostedAnimationTransaction: Sendable {
    let animation: Animation?
    private static let key = "Cra.SwiftUI.animationTransaction"

    static var current: Self? { Thread.current.threadDictionary[key] as? Self }

    func run<Result>(_ body: () throws -> Result) rethrows -> Result {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[Self.key]
        dictionary[Self.key] = self
        defer {
            if let previous { dictionary[Self.key] = previous }
            else { dictionary.removeObject(forKey: Self.key) }
        }
        return try body()
    }
}

public struct Transaction: Sendable {
    public var animation: Animation?
    public var disablesAnimations = false

    public init(animation: Animation? = nil) {
        self.animation = animation
    }
}

@discardableResult
public func withTransaction<Result>(_ transaction: Transaction, _ body: () throws -> Result) rethrows -> Result {
    let effective = transaction.disablesAnimations ? nil : transaction.animation
    return try HostedAnimationTransaction(animation: effective).run(body)
}

@discardableResult
public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try HostedAnimationTransaction(animation: animation).run(body)
}

public struct AnyTransition {
    private struct Effect {
        var fades = false
        var scale: CGFloat = 1
        var offset = CGSize.zero
        var edges: [Edge] = []

        func combined(with other: Self) -> Self {
            Effect(fades: fades || other.fades, scale: scale * other.scale,
                   offset: CGSize(width: offset.width + other.offset.width, height: offset.height + other.offset.height),
                   edges: edges + other.edges)
        }

        func transform(in view: NSView, layer: CALayer) -> CATransform3D {
            let bounds = view.bounds
            var vector = offset
            for edge in edges {
                switch edge {
                case .top: vector.height += bounds.height
                case .leading: vector.width -= bounds.width
                case .bottom: vector.height -= bounds.height
                case .trailing: vector.width += bounds.width
                }
            }
            let x = bounds.width * (0.5 - layer.anchorPoint.x)
            let y = bounds.height * (0.5 - layer.anchorPoint.y)
            var matrix = CATransform3DMakeTranslation(x + vector.width, y + vector.height, 0)
            matrix = CATransform3DScale(matrix, scale, scale, 1)
            matrix = CATransform3DTranslate(matrix, -x, -y, 0)
            return CATransform3DConcat(matrix, layer.transform)
        }
    }

    private var insertion: Effect
    private var removal: Effect
    private init(_ effect: Effect) { insertion = effect; removal = effect }

    public static let identity = AnyTransition(Effect())
    public static let opacity = AnyTransition(Effect(fades: true))
    public static let scale = AnyTransition.scale(scale: 0.75)

    public static func scale(scale: CGFloat) -> AnyTransition {
        AnyTransition(Effect(scale: max(0.001, scale.isFinite ? scale : 1)))
    }

    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition {
        AnyTransition(Effect(offset: CGSize(width: x.isFinite ? x : 0, height: y.isFinite ? -y : 0)))
    }

    public static func move(edge: Edge) -> AnyTransition { AnyTransition(Effect(edges: [edge])) }

    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
        var result = insertion
        result.removal = removal.removal
        return result
    }

    public func combined(with other: AnyTransition) -> AnyTransition {
        var result = AnyTransition(insertion.combined(with: other.insertion))
        result.removal = removal.combined(with: other.removal)
        return result
    }

    @MainActor func apply(to view: NSView, animation: Animation, inserting: Bool) {
        guard animation.canPlay(in: view) else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let effect = inserting ? insertion : removal
        let presented = layer.presentation()
        let start = animation.delayTime > 0 ? CACurrentMediaTime() + animation.delayTime : 0
        func animate(_ key: String, from: Any, to: Any) {
            let basic = CABasicAnimation(keyPath: key)
            basic.fromValue = from
            basic.toValue = to
            basic.duration = animation.duration
            basic.beginTime = start
            basic.fillMode = .backwards
            basic.timingFunction = animation.timing
            layer.add(basic, forKey: "SwiftUI.transition.\(key)")
        }
        if effect.fades {
            animate("opacity", from: inserting ? 0 : Double(presented?.opacity ?? layer.opacity),
                    to: inserting ? Double(layer.opacity) : 0)
        }
        if effect.scale != 1 || effect.offset != .zero || !effect.edges.isEmpty {
            let hidden = effect.transform(in: view, layer: layer)
            animate("transform", from: inserting ? hidden : presented?.transform ?? layer.transform,
                    to: inserting ? layer.transform : hidden)
        }
    }
}

public struct AnimatedValueView<Content: View, Value: Equatable>: View {
    let content: Content
    let animation: Animation?
    let value: Value
    public var body: Never { fatalError("AnimatedValueView is rendered by its host") }
}

final class AnimationInput<Value: Equatable> {
    private var previous: Value?

    func changed(_ value: Value) -> Bool {
        defer { previous = value }
        guard let previous else { return false }
        return previous != value
    }
}

public extension View {
    func transition(_ transition: AnyTransition) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .transition(transition))
    }

    func animation<Value: Equatable>(_ animation: Animation?, value: Value) -> AnimatedValueView<Self, Value> {
        AnimatedValueView(content: self, animation: animation, value: value)
    }

    func transaction(_ transform: @escaping (inout Transaction) -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .transaction(transform))
    }
}
