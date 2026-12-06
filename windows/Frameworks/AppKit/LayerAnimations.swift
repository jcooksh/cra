import Foundation
import CoreGraphics

public enum CAMediaTimingFillMode { case removed, forwards, backwards, both }

public protocol CAAction {
    func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?)
}

extension NSNull: CAAction {
    public func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {}
}

@MainActor public protocol CAAnimationDelegate: AnyObject {
    func animationDidStart(_ animation: CAAnimation)
    func animationDidStop(_ animation: CAAnimation, finished: Bool)
}

public extension CAAnimationDelegate {
    func animationDidStart(_ animation: CAAnimation) {}
    func animationDidStop(_ animation: CAAnimation, finished: Bool) {}
}

open class CAAnimation: CAAction, NSCopying {
    public func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {
        (object as? CALayer)?.add(self, forKey: event)
    }

    public var duration: CFTimeInterval = 0
    public var timingFunction: CAMediaTimingFunction?
    public var repeatCount: Float = 0
    public var beginTime: CFTimeInterval = 0
    public var autoreverses = false
    public var fillMode: CAMediaTimingFillMode = .removed
    public var isRemovedOnCompletion = true
    public var timeOffset: CFTimeInterval = 0
    public var keyPath: String?
    public var delegate: (any CAAnimationDelegate)?
    public var isAdditive = false
    public var isCumulative = false

    public init(keyPath: String? = nil) { self.keyPath = keyPath }

    func copyBaseProperties(to copy: CAAnimation) {
        copy.duration = duration
        copy.timingFunction = timingFunction
        copy.repeatCount = repeatCount
        copy.beginTime = beginTime
        copy.autoreverses = autoreverses
        copy.fillMode = fillMode
        copy.isRemovedOnCompletion = isRemovedOnCompletion
        copy.timeOffset = timeOffset
        copy.keyPath = keyPath
        copy.delegate = delegate
        copy.isAdditive = isAdditive
        copy.isCumulative = isCumulative
    }

    open func copy() -> Any {
        let clone = CAAnimation(keyPath: keyPath)
        copyBaseProperties(to: clone)
        return clone
    }

    open func copy(with zone: NSZone?) -> Any { copy() }
}

public final class CAAnimationGroup: CAAnimation {
    public var animations: [CAAnimation]?

    public override func copy() -> Any {
        let clone = CAAnimationGroup(keyPath: keyPath)
        copyBaseProperties(to: clone)
        clone.animations = animations?.compactMap { $0.copy() as? CAAnimation }
        return clone
    }
}

open class CABasicAnimation: CAAnimation {
    public var fromValue: Any?
    public var toValue: Any?
    public var byValue: Any?

    open override func copy() -> Any {
        let clone = CABasicAnimation(keyPath: keyPath)
        copyBaseProperties(to: clone)
        clone.fromValue = fromValue
        clone.toValue = toValue
        clone.byValue = byValue
        return clone
    }
}

public final class CAKeyframeAnimation: CAAnimation {
    public enum CalculationMode { case linear, discrete, paced, cubic, cubicPaced }
    public var values: [Any]?
    public var keyTimes: [NSNumber]?
    public var timingFunctions: [CAMediaTimingFunction]?
    public var calculationMode: CalculationMode = .linear

    public override func copy() -> Any {
        let clone = CAKeyframeAnimation(keyPath: keyPath)
        copyBaseProperties(to: clone)
        clone.values = values
        clone.keyTimes = keyTimes
        clone.timingFunctions = timingFunctions
        clone.calculationMode = calculationMode
        return clone
    }
}

public struct CATransitionType: RawRepresentable, Equatable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fade = Self(rawValue: "fade")
    public static let moveIn = Self(rawValue: "moveIn")
    public static let push = Self(rawValue: "push")
    public static let reveal = Self(rawValue: "reveal")
}

public struct CATransitionSubtype: RawRepresentable, Equatable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fromRight = Self(rawValue: "fromRight")
    public static let fromLeft = Self(rawValue: "fromLeft")
    public static let fromTop = Self(rawValue: "fromTop")
    public static let fromBottom = Self(rawValue: "fromBottom")
}

open class CATransition: CAAnimation {
    public var type: CATransitionType = .fade
    public var subtype: CATransitionSubtype?
    public var startProgress: Float = 0
    public var endProgress: Float = 1

    open override func copy() -> Any {
        let clone = CATransition(keyPath: keyPath)
        copyBaseProperties(to: clone)
        clone.type = type
        clone.subtype = subtype
        clone.startProgress = startProgress
        clone.endProgress = endProgress
        return clone
    }
}

enum LayerAnimationProperty: String {
    case opacity
    case strokeStart
    case strokeEnd
    case bounds
    case position
    case height = "bounds.size.height"
    case width = "bounds.size.width"
    case positionX = "position.x"
    case rotationZ = "transform.rotation.z"
    case scale = "transform.scale"
    case translationX = "transform.translation.x"
    case translationY = "transform.translation.y"
    case sublayerTranslationY = "sublayerTransform.translation.y"
    case transform
    case sublayerTransform
}

enum LayerAnimationValue {
    case scalar(CGFloat)
    case matrix(CATransform3D)
    case point(CGPoint)
    case rect(CGRect)

    func interpolated(to: Self, progress: Double) -> Self {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        switch (self, to) {
        case (.point(let a), .point(let b)): return .point(CGPoint(x: mix(a.x, b.x), y: mix(a.y, b.y)))
        case (.rect(let a), .rect(let b)):
            return .rect(CGRect(x: mix(a.origin.x, b.origin.x), y: mix(a.origin.y, b.origin.y),
                                width: mix(a.width, b.width), height: mix(a.height, b.height)))
        case (.scalar(let a), .scalar(let b)): return .scalar(a + (b - a) * progress)
        case (.matrix(let a), .matrix(let b)): return .matrix(a.animated(toward: b, progress: progress))
        default: return self
        }
    }

    var scalar: CGFloat? {
        guard case .scalar(let value) = self else { return nil }
        return value
    }

    var matrix: CATransform3D? {
        guard case .matrix(let value) = self else { return nil }
        return value
    }

    var point: CGPoint? {
        guard case .point(let value) = self else { return nil }
        return value
    }

    var rect: CGRect? {
        guard case .rect(let value) = self else { return nil }
        return value
    }
}

private struct AnimationClock {
    let begin: Double
    let duration: Double
    let offset: Double
    let activeDuration: Double
    let fill: CAMediaTimingFillMode
    let autoreverses: Bool

    init?(_ animation: CAAnimation, duration: Double, begin: Double) {
        guard begin.isFinite, duration.isFinite, duration > 0,
              !animation.repeatCount.isNaN, animation.repeatCount >= 0,
              animation.timeOffset.isFinite, animation.timeOffset >= 0 else { return nil }
        self.begin = begin
        self.duration = duration
        offset = animation.timeOffset
        fill = animation.fillMode
        autoreverses = animation.autoreverses
        let repeats = animation.repeatCount == 0 ? 1 : Double(animation.repeatCount)
        activeDuration = duration * (autoreverses ? 2 : 1) * repeats
    }

    var end: Double { max(0, begin + activeDuration - offset) }

    func fraction(at time: Double) -> Double? {
        let local = time - begin + offset
        if local < 0 { return fill == .backwards || fill == .both ? 0 : nil }
        if local > activeDuration && fill != .forwards && fill != .both { return nil }
        let cycle = autoreverses ? 2.0 : 1.0
        let step = min(local, activeDuration) / duration
        let phase = step.truncatingRemainder(dividingBy: cycle)
        if phase == 0, local >= activeDuration, !autoreverses { return 1 }
        return phase > 1 ? 2 - phase : phase
    }
}

private struct AnimationNode {
    typealias Values = (LayerAnimationProperty) -> (current: LayerAnimationValue, model: LayerAnimationValue)?
    let clock: AnimationClock
    private let sample: (LayerAnimationProperty, Double) -> LayerAnimationValue?

    init?(_ animation: CAAnimation, key: String?, begin: Double, duration: Double,
          depth: Int = 0, values: Values) {
        guard depth < 32, let clock = AnimationClock(animation, duration: duration, begin: begin) else { return nil }
        self.clock = clock
        let timing = animation.timingFunction
        if let group = animation as? CAAnimationGroup {
            let children = (group.animations ?? []).compactMap { child in
                AnimationNode(child, key: nil, begin: child.beginTime, duration: child.duration == 0 ? duration : child.duration,
                              depth: depth + 1, values: values)
            }
            guard !children.isEmpty else { return nil }
            sample = { property, fraction in
                let time = (timing?.progress(at: fraction) ?? fraction) * duration
                return children.reversed().lazy.compactMap { $0.value(for: property, at: time) }.first
            }
            return
        }
        guard let path = animation.keyPath ?? key, let property = LayerAnimationProperty(rawValue: path),
              let (current, model) = values(property) else { return nil }
        let curve: (Double) -> LayerAnimationValue
        func value(_ input: Any?) -> LayerAnimationValue? {
            switch model {
            case .scalar: return Self.scalar(input).map(LayerAnimationValue.scalar)
            case .matrix:
                guard let matrix = CATransform3D(animationValue: input), matrix.isFinite else { return nil }
                return .matrix(matrix)
            case .point:
                guard let point = input as? CGPoint, point.x.isFinite, point.y.isFinite else { return nil }
                return .point(point)
            case .rect:
                guard let rect = input as? CGRect,
                      [rect.origin.x, rect.origin.y, rect.width, rect.height].allSatisfy(\.isFinite) else { return nil }
                return .rect(rect)
            }
        }
        if let basic = animation as? CABasicAnimation {
            let from: LayerAnimationValue
            let to: LayerAnimationValue
            if let current = current.scalar, let model = model.scalar {
                let endpoints = Self.endpoints(for: basic, current: current, model: model)
                guard endpoints.0.isFinite, endpoints.1.isFinite else { return nil }
                (from, to) = (.scalar(endpoints.0), .scalar(endpoints.1))
            } else {
                let start = value(basic.fromValue)
                let end = value(basic.toValue)
                guard basic.fromValue == nil || start != nil, basic.toValue == nil || end != nil,
                      basic.byValue == nil else { return nil }
                from = start ?? current
                to = end ?? model
            }
            let spring = (basic as? CASpringAnimation)?.dynamics
            curve = { fraction in
                let progress = spring?(fraction * duration) ?? timing?.progress(at: fraction) ?? fraction
                return from.interpolated(to: to, progress: progress)
            }
        } else if let keyframe = animation as? CAKeyframeAnimation, let entries = keyframe.values, entries.count >= 2 {
            let values = entries.compactMap(value)
            let times = keyframe.keyTimes?.map(\.doubleValue) ?? entries.indices.map { Double($0) / Double(entries.count - 1) }
            let timings = keyframe.timingFunctions
            guard values.count == entries.count, times.count == entries.count,
                  times.first == 0, times.last == 1,
                  zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }),
                  timings == nil || timings?.count == entries.count - 1 else { return nil }
            curve = { time in
                let fraction = timing?.progress(at: time) ?? time
                let end = times.indices.dropFirst().first(where: { times[$0] >= fraction }) ?? values.count - 1
                let start = end - 1
                let progress = (fraction - times[start]) / (times[end] - times[start])
                return values[start].interpolated(to: values[end], progress: timings?[start].progress(at: progress) ?? progress)
            }
        } else {
            return nil
        }
        sample = { requested, time in requested == property ? curve(time) : nil }
    }

    func value(for property: LayerAnimationProperty, at time: Double) -> LayerAnimationValue? {
        guard let fraction = clock.fraction(at: time) else { return nil }
        return sample(property, fraction)
    }

    // Endpoint defaults adapted from WinObjC CABasicAnimation::_createAnimation.
    // Copyright (c) 2015 Microsoft Corporation. MIT license in resources/licenses/WinObjC.txt.
    // https://github.com/microsoft/WinObjC/blob/94f6b5bfdc09d945e30607b56124b6f94a5b9d7b/Frameworks/QuartzCore/CABasicAnimation.mm
    private static func endpoints(for animation: CABasicAnimation, current: CGFloat, model: CGFloat) -> (CGFloat, CGFloat) {
        let from = scalar(animation.fromValue)
        let to = scalar(animation.toValue)
        let delta = scalar(animation.byValue)
        if let from { return (from, to ?? delta.map { from + $0 } ?? model) }
        if let to { return (delta.map { to - $0 } ?? current, to) }
        return (current, delta.map { current + $0 } ?? model)
    }

    private static func scalar(_ input: Any?) -> CGFloat? {
        if let value = input as? CGFloat, value.isFinite { return value }
        guard let value = input as? NSNumber, value.doubleValue.isFinite else { return nil }
        return CGFloat(value.doubleValue)
    }

}

final class LayerPlayback {
    let key: String?
    let animation: CAAnimation
    private let node: AnimationNode
    private let start: Double
    private let removeOnCompletion: Bool
    private let delegate: (any CAAnimationDelegate)?
    private var startedAt: Double?
    private var timer: WindowAnimation?
    private var completion: (() -> Void)?
    private var didStart = false
    private var didStop = false

    init?(_ animation: CAAnimation, key: String?,
          values: (LayerAnimationProperty) -> (current: LayerAnimationValue, model: LayerAnimationValue)?) {
        let now = CACurrentMediaTime()
        start = animation.beginTime == 0 ? now : animation.beginTime
        let delay = animation.beginTime == 0 ? 0 : animation.beginTime - now
        guard let node = AnimationNode(animation, key: key, begin: delay, duration: animation.duration,
                                       values: values) else { return nil }
        self.node = node
        self.key = key
        self.animation = animation
        removeOnCompletion = animation.isRemovedOnCompletion
        delegate = animation.delegate
    }

    func value(for property: LayerAnimationProperty) -> LayerAnimationValue? {
        let elapsed = startedAt.map { CACurrentMediaTime() - $0 } ?? min(0, node.clock.begin)
        return node.value(for: property, at: elapsed)
    }

    func schedule(redraw: @escaping () -> Void, remove: @escaping () -> Void) {
        completion = CATransaction.startExplicitAnimation { [weak self] in
            guard let self, !self.didStop else { return }
            MainActor.assumeIsolated {
                // Root beginTime is a host timestamp. A zero start enters at transaction commit.
                let origin = self.node.clock.begin == 0 ? CACurrentMediaTime() : self.start - self.node.clock.begin
                self.startedAt = origin
                let elapsed = CACurrentMediaTime() - origin
                let remaining = self.node.clock.end - elapsed
                self.reportStart(at: elapsed)
                let finish = { [weak self] in
                    guard let self else { return }
                    self.reportStart(at: self.node.clock.end)
                    self.stop(finished: true)
                    if self.removeOnCompletion { remove() }
                }
                if remaining > 0 {
                    self.timer = WindowAnimation(duration: remaining, timing: nil) { [weak self] _, finished in
                        self?.reportStart(at: CACurrentMediaTime() - origin)
                        if finished { finish() }
                        redraw()
                    }
                } else {
                    finish()
                }
                redraw()
            }
        }
    }

    private func reportStart(at elapsed: Double) {
        guard !didStart, !didStop, elapsed >= node.clock.begin - node.clock.offset else { return }
        didStart = true
        if let delegate {
            DispatchQueue.main.async { [animation] in delegate.animationDidStart(animation) }
        }
    }

    func stop(finished: Bool) {
        guard !didStop else { return }
        didStop = true
        timer = nil
        let complete = completion
        completion = nil
        if let delegate {
            DispatchQueue.main.async { [animation] in delegate.animationDidStop(animation, finished: finished) }
        }
        complete?()
    }

    deinit { stop(finished: false) }
}
