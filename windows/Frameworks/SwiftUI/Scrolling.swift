import AppKit

public enum Axis {
    public enum Set { case vertical }
}

public struct UnitPoint {
    let verticalFraction: CGFloat
    public static let top = Self(verticalFraction: 1)
    public static let center = Self(verticalFraction: 0.5)
    public static let bottom = Self(verticalFraction: 0)
}

public enum ScrollIndicatorVisibility { case automatic, visible, hidden, never }

public struct ScrollView<Content: View>: View {
    let content: Content

    public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> Content) {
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
    }

    let content: Content
    let value: Value
    let action: (Value, Value) -> Void

    public var body: Never { fatalError("OnChangeView is rendered by its host") }

    func registerChange(at identity: HostedIdentity) {
        guard let state = identity.state else { return }
        let key = HostingStateContext.Key(path: identity.path, view: ObjectIdentifier(Self.self), field: 0)
        let values = state.retain(Values(), at: key)
        let previous = values.previous
        values.previous = value
        if let previous, previous != value {
            state.afterUpdate { action(previous, value) }
        }
    }
}

public extension View {
    func onChange<Value: Equatable>(of value: Value, _ action: @escaping (Value, Value) -> Void) -> OnChangeView<Self, Value> {
        OnChangeView(content: self, value: value, action: action)
    }
}
