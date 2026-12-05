import AppKit
import Foundation

public struct Animation {
    let duration: TimeInterval
    let timing: CAMediaTimingFunctionName

    public static func easeOut(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: .easeOut)
    }

    public static func easeInOut(duration: TimeInterval = 0.35) -> Animation {
        Animation(duration: duration, timing: .easeInEaseOut)
    }
}

public struct AnyTransition {
    var fades: Bool
    var scales: Bool

    public static let opacity = AnyTransition(fades: true, scales: false)
    public static let scale = AnyTransition(fades: false, scales: true)

    public func combined(with other: AnyTransition) -> AnyTransition {
        AnyTransition(fades: fades || other.fades, scales: scales || other.scales)
    }

    @MainActor func apply(to view: NSView, animation: Animation, inserting: Bool) {
        guard animation.duration.isFinite, animation.duration > 0,
              view.window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        func animate(_ key: String, hidden: Double, shown: Double) {
            let basic = CABasicAnimation(keyPath: key)
            basic.fromValue = inserting ? hidden : shown
            basic.toValue = inserting ? shown : hidden
            basic.duration = animation.duration
            basic.timingFunction = CAMediaTimingFunction(name: animation.timing)
            layer.add(basic, forKey: "SwiftUI.transition.\(key)")
        }
        if fades { animate("opacity", hidden: 0, shown: Double(layer.opacity)) }
        if scales { animate("transform.scale", hidden: 0.75, shown: 1) }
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
}
