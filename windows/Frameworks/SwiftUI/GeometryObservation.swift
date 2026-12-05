import Foundation

public struct GeometryProxy {
    public let size: CGSize
}

public struct GeometryObservationView<Content: View, Value: Equatable>: View {
    let content: Content
    let transform: (GeometryProxy) -> Value
    let action: (Value) -> Void

    public var body: Never { fatalError("GeometryObservationView is rendered by its host") }
}

public extension View {
    func onGeometryChange<Value: Equatable>(for type: Value.Type, of transform: @escaping (GeometryProxy) -> Value,
                                            action: @escaping (Value) -> Void) -> GeometryObservationView<Self, Value> {
        GeometryObservationView(content: self, transform: transform, action: action)
    }
}

@MainActor final class GeometryReading<Value: Equatable> {
    private var previous: Value?

    func deliver(_ value: Value, to action: (Value) -> Void) {
        guard previous != value else { return }
        previous = value
        action(value)
    }
}
