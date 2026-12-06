import AppKit

public enum Axis {
    public struct Set: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let horizontal = Self(rawValue: 1)
        public static let vertical = Self(rawValue: 2)
    }
}

public struct UnitPoint: Equatable, Hashable, Sendable {
    public var x: CGFloat
    public var y: CGFloat

    public init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    var verticalFraction: CGFloat { 1 - y }

    public static let zero = Self(x: 0, y: 0)
    public static let topLeading = Self(x: 0, y: 0)
    public static let top = Self(x: 0.5, y: 0)
    public static let topTrailing = Self(x: 1, y: 0)
    public static let leading = Self(x: 0, y: 0.5)
    public static let center = Self(x: 0.5, y: 0.5)
    public static let trailing = Self(x: 1, y: 0.5)
    public static let bottomLeading = Self(x: 0, y: 1)
    public static let bottom = Self(x: 0.5, y: 1)
    public static let bottomTrailing = Self(x: 1, y: 1)
}

public enum ScrollIndicatorVisibility { case automatic, visible, hidden, never }

public struct ScrollView<Content: View>: View {
    let content: Content
    let axes: Axis.Set
    let showsIndicators: Bool

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    public var body: Never { fatalError("ScrollView is rendered by its host") }
}

protocol HostedScrollTarget: AnyObject {
    @MainActor func scroll(to id: AnyHashable, anchor: UnitPoint?)
}

final class HostedScrollCoordinator {
    weak var target: (any HostedScrollTarget)?
}

public struct ScrollViewProxy {
    let coordinator: HostedScrollCoordinator

    @MainActor public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        coordinator.target?.scroll(to: AnyHashable(id), anchor: anchor)
    }
}

public struct ScrollViewReader<Content: View>: View {
    let content: (ScrollViewProxy) -> Content

    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {
        self.content = content
    }

    public var body: Never { fatalError("ScrollViewReader is rendered by its host") }
}

public struct OnChangeView<Content: View, Value: Equatable>: View {
    final class Values {
        var previous: Value?
        var didAppear = false
    }

    let content: Content
    let value: Value
    let initial: Bool
    let action: (Value, Value) -> Void

    public var body: Never { fatalError("OnChangeView is rendered by its host") }

    func registerChange(at identity: HostedIdentity) {
        guard let state = identity.state else { return }
        let key = HostingStateContext.Key(path: identity.path, view: ObjectIdentifier(Self.self), field: 0)
        let values = state.retain(Values(), at: key)
        let previous = values.previous
        values.previous = .some(value)
        if initial {
            state.onAppear(at: identity.path) {
                values.didAppear = true
                action(value, value)
            }
        }
        if let previous, previous != value, !initial || values.didAppear {
            state.afterUpdate { action(previous, value) }
        }
    }
}

public extension View {
    func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
                                    _ action: @escaping (Value, Value) -> Void) -> OnChangeView<Self, Value> {
        OnChangeView(content: self, value: value, initial: initial, action: action)
    }

    func onChange<Value: Equatable>(of value: Value, initial: Bool = false,
                                    _ action: @escaping () -> Void) -> OnChangeView<Self, Value> {
        onChange(of: value, initial: initial) { _, _ in action() }
    }

    func scrollIndicatorsFlash(onAppear: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func scrollIndicatorsFlash(trigger value: some Equatable) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }
}
