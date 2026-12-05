import Foundation

public class CAAnimation {
    public var duration: CFTimeInterval = 0
    public var timingFunction: CAMediaTimingFunction?
    public var repeatCount: Float = 0
    public var timeOffset: CFTimeInterval = 0
    public var keyPath: String?

    public init(keyPath: String? = nil) { self.keyPath = keyPath }
}

public class CABasicAnimation: CAAnimation {
    public var fromValue: Any?
    public var toValue: Any?
    public var byValue: Any?
}

public final class CAKeyframeAnimation: CAAnimation {
    public enum CalculationMode { case linear }
    public var values: [Any]?
    public var keyTimes: [NSNumber]?
    public var timingFunctions: [CAMediaTimingFunction]?
    public var calculationMode: CalculationMode = .linear
}

enum LayerAnimationProperty: String {
    case opacity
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

    func interpolated(to: Self, progress: Double) -> Self {
        switch (self, to) {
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
}

final class LayerPlayback {
    let key: String?
    let property: LayerAnimationProperty
    private let duration: Double
    private let repeatCount: Double
    private let offset: Double
    let animation: CAAnimation
    private let sample: (Double) -> LayerAnimationValue
    private var startedAt: Double?
    private var timer: WindowAnimation?
    private var completion: (() -> Void)?

    init?(_ animation: CAAnimation, key: String?, property: LayerAnimationProperty, current: LayerAnimationValue, model: LayerAnimationValue) {
        guard animation.duration.isFinite, animation.duration > 0,
              !animation.repeatCount.isNaN, animation.repeatCount >= 0,
              animation.timeOffset.isFinite, animation.timeOffset >= 0 else { return nil }
        self.key = key
        self.property = property
        self.animation = animation
        self.duration = animation.duration
        self.repeatCount = max(1, Double(animation.repeatCount))
        self.offset = animation.timeOffset

        func value(_ input: Any?) -> LayerAnimationValue? {
            if model.matrix != nil {
                guard let matrix = input as? CATransform3D, matrix.isFinite else { return nil }
                return .matrix(matrix)
            }
            return Self.scalar(input).map(LayerAnimationValue.scalar)
        }
        let overallTiming = animation.timingFunction
        if let basic = animation as? CABasicAnimation {
            let from: LayerAnimationValue
            let to: LayerAnimationValue
            if let current = current.scalar, let model = model.scalar {
                let endpoints = Self.endpoints(for: basic, current: current, model: model)
                guard endpoints.0.isFinite, endpoints.1.isFinite else { return nil }
                (from, to) = (.scalar(endpoints.0), .scalar(endpoints.1))
            } else {
                from = value(basic.fromValue) ?? current
                to = value(basic.toValue) ?? model
            }
            let spring = (basic as? CASpringAnimation)?.dynamics
            let duration = animation.duration
            sample = { fraction in
                let progress = spring?(fraction * duration) ?? overallTiming?.progress(at: fraction) ?? fraction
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
            sample = { time in
                let fraction = overallTiming?.progress(at: time) ?? time
                let end = times.indices.dropFirst().first(where: { times[$0] >= fraction }) ?? values.count - 1
                let start = end - 1
                let progress = (fraction - times[start]) / (times[end] - times[start])
                return values[start].interpolated(to: values[end], progress: timings?[start].progress(at: progress) ?? progress)
            }
        } else {
            return nil
        }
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

    var value: LayerAnimationValue {
        let elapsed = startedAt.map { CACurrentMediaTime() - $0 } ?? 0
        let output = max(0, elapsed + offset) / duration
        let fraction = output >= repeatCount
            ? (repeatCount.truncatingRemainder(dividingBy: 1) == 0 ? 1 : repeatCount.truncatingRemainder(dividingBy: 1))
            : output.truncatingRemainder(dividingBy: 1)
        return sample(fraction)
    }

    func schedule(redraw: @escaping () -> Void, remove: @escaping () -> Void) {
        completion = CATransaction.startExplicitAnimation { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.startedAt = CACurrentMediaTime()
                let remaining = self.duration * self.repeatCount - self.offset
                guard remaining > 0 else {
                    remove()
                    return
                }
                self.timer = WindowAnimation(duration: remaining, timing: nil) { _, finished in
                    if finished { remove() }
                    redraw()
                }
                redraw()
            }
        }
    }

    deinit { completion?() }
}
