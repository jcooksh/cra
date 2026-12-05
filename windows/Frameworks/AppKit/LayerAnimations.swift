import Foundation

public class CAAnimation {
    public var duration: CFTimeInterval = 0
    public var timingFunction: CAMediaTimingFunction?
    public var repeatCount: Float = 0
    public var timeOffset: CFTimeInterval = 0
    public var keyPath: String?

    public init(keyPath: String? = nil) { self.keyPath = keyPath }
}

public final class CABasicAnimation: CAAnimation {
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
}

final class LayerPlayback {
    let key: String?
    let property: LayerAnimationProperty
    private let duration: Double
    private let repeatCount: Double
    private let offset: Double
    private let sample: (Double) -> CGFloat
    private var startedAt: Double?
    private var timer: WindowAnimation?
    private var completion: (() -> Void)?

    init?(_ animation: CAAnimation, key: String?, property: LayerAnimationProperty, current: CGFloat, model: CGFloat) {
        guard animation.duration.isFinite, animation.duration > 0,
              !animation.repeatCount.isNaN, animation.repeatCount >= 0,
              animation.timeOffset.isFinite, animation.timeOffset >= 0 else { return nil }
        self.key = key
        self.property = property
        self.duration = animation.duration
        self.repeatCount = max(1, Double(animation.repeatCount))
        self.offset = animation.timeOffset

        let overallTiming = animation.timingFunction
        if let basic = animation as? CABasicAnimation {
            let (from, to) = Self.endpoints(for: basic, current: current, model: model)
            guard from.isFinite, to.isFinite else { return nil }
            sample = { fraction in
                from + (to - from) * CGFloat(overallTiming?.progress(at: fraction) ?? fraction)
            }
        } else if let keyframe = animation as? CAKeyframeAnimation, let entries = keyframe.values, entries.count >= 2 {
            let values = entries.compactMap(Self.scalar)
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
                return values[start] + (values[end] - values[start]) * CGFloat(timings?[start].progress(at: progress) ?? progress)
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
        guard let value = input as? NSNumber, value.doubleValue.isFinite else { return nil }
        return CGFloat(value.doubleValue)
    }

    var value: CGFloat {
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
