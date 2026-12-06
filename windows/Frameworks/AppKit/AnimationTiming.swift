import Foundation

public typealias CFTimeInterval = Double

public struct CAMediaTimingFunctionName: RawRepresentable, Equatable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let `default` = Self(rawValue: "default")
    public static let linear = Self(rawValue: "linear")
    public static let easeIn = Self(rawValue: "easeIn")
    public static let easeOut = Self(rawValue: "easeOut")
    public static let easeInEaseOut = Self(rawValue: "easeInEaseOut")
}

public final class CAMediaTimingFunction: Sendable {
    private let x1: Double
    private let y1: Double
    private let x2: Double
    private let y2: Double
    private let curve: (@Sendable (Double) -> Double)?

    public init(controlPoints x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) {
        self.x1 = Double(x1)
        self.y1 = Double(y1)
        self.x2 = Double(x2)
        self.y2 = Double(y2)
        curve = nil
    }

    init(curve: @escaping @Sendable (Double) -> Double) {
        x1 = 0
        y1 = 0
        x2 = 1
        y2 = 1
        self.curve = curve
    }

    public convenience init(name: CAMediaTimingFunctionName) {
        switch name {
        case .linear: self.init(controlPoints: 0, 0, 1, 1)
        case .easeIn: self.init(controlPoints: 0.42, 0, 1, 1)
        case .easeOut: self.init(controlPoints: 0, 0, 0.58, 1)
        case .easeInEaseOut: self.init(controlPoints: 0.42, 0, 0.58, 1)
        default: self.init(controlPoints: 0.25, 0.1, 0.25, 1)
        }
    }

    func progress(at fraction: Double) -> Double {
        if fraction <= 0 { return 0 }
        if fraction >= 1 { return 1 }
        if let curve { return curve(fraction) }
        var lower = 0.0
        var upper = 1.0
        // Invert the time axis before measuring the distance along the curve.
        for _ in 0..<26 {
            let t = (lower + upper) / 2
            if coordinate(t, x1, x2) < fraction { lower = t }
            else { upper = t }
        }
        return coordinate((lower + upper) / 2, y1, y2)
    }

    private func coordinate(_ t: Double, _ first: Double, _ second: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * first + 3 * u * t * t * second + t * t * t
    }
}

@_spi(WindowsHosting) public final class WindowAnimation {
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    @MainActor public init(duration: CFTimeInterval, timing: CAMediaTimingFunction?, delay: CFTimeInterval = 0,
                           repeats: Bool = false, autoreverses: Bool = false,
                           update: @escaping @MainActor (CGFloat, Bool) -> Void) {
        let began = CACurrentMediaTime() + delay
        timer.schedule(deadline: .now() + .milliseconds(16), repeating: .milliseconds(16), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated {
                let elapsed = max(0, (CACurrentMediaTime() - began) / duration)
                let finished = !repeats && elapsed >= 1
                let position = repeats ? elapsed.truncatingRemainder(dividingBy: autoreverses ? 2 : 1) : min(1, elapsed)
                let progress = position > 1 ? 2 - position : position
                if finished { self.timer.cancel() }
                update(CGFloat(timing?.progress(at: progress) ?? progress), finished)
            }
        }
        timer.resume()
    }

    deinit { timer.cancel() }
}

public final class NSWindowAnimator {
    private weak var window: NSWindow?
    init(_ window: NSWindow) { self.window = window }

    @MainActor public func setFrame(_ frame: NSRect, display: Bool) {
        guard let window else { return }
        let from = window.frame
        guard frame.width > 0, frame.height > 0, frame.minX.isFinite, frame.minY.isFinite,
              frame.width.isFinite, frame.height.isFinite else { return }
        guard let context = NSAnimationContext.active, context.duration.isFinite, context.duration > 0,
              window.isVisible, from != frame else {
            window.setFrame(frame, display: display)
            return
        }
        window.frameAnimation = WindowAnimation(duration: context.duration, timing: context.timingFunction) { [weak window] progress, finished in
            guard let window else { return }
            if finished { window.frameAnimation = nil }
            let position = NSRect(x: from.minX + (frame.minX - from.minX) * progress,
                                  y: from.minY + (frame.minY - from.minY) * progress,
                                  width: from.width + (frame.width - from.width) * progress,
                                  height: from.height + (frame.height - from.height) * progress)
            window.applyAnimatedFrame(finished ? frame : position, display: display)
        }
    }

    @MainActor public var alphaValue: CGFloat {
        get { window?.alphaValue ?? 0 }
        set {
            guard let window, newValue.isFinite else { return }
            let from = window.alphaValue
            let target = min(1, max(0, newValue))
            guard let context = NSAnimationContext.active, context.duration.isFinite, context.duration > 0,
                  window.isVisible, from != target else {
                window.alphaValue = target
                return
            }
            window.opacityAnimation = WindowAnimation(duration: context.duration, timing: context.timingFunction) { [weak window] progress, finished in
                if finished { window?.opacityAnimation = nil }
                window?.applyAnimatedOpacity(finished ? target : from + (target - from) * progress)
            }
        }
    }
}

public extension NSWindow {
    func animator() -> NSWindowAnimator { NSWindowAnimator(self) }
}
