import AppKit
import Observation

@preconcurrency @MainActor
public struct DismissAction {
    let dismiss: @MainActor () -> Void

    public func callAsFunction() { dismiss() }
}

public struct EnvironmentValues {
    public internal(set) var dismiss = DismissAction(dismiss: {})
    var objects: [ObjectIdentifier: AnyObject] = [:]
}

protocol HostedEnvironmentProperty {
    func bind(to environment: EnvironmentValues)
}

@propertyWrapper
public struct Environment<Value>: HostedEnvironmentProperty {
    private final class Storage {
        var environment = EnvironmentValues()
    }

    private let storage = Storage()
    private let read: (EnvironmentValues) -> Value

    public init(_ keyPath: KeyPath<EnvironmentValues, Value>) {
        read = { $0[keyPath: keyPath] }
    }

    public init(_ object: Value.Type) where Value: AnyObject, Value: Observable {
        read = { environment in
            guard let value = environment.objects[ObjectIdentifier(object)] as? Value else {
                preconditionFailure("Missing SwiftUI environment object of type \(object)")
            }
            return value
        }
    }

    public init<Object>(_ object: Object.Type) where Value == Object?, Object: AnyObject, Object: Observable {
        read = { $0.objects[ObjectIdentifier(object)] as? Object }
    }

    public var wrappedValue: Value { read(storage.environment) }

    func bind(to environment: EnvironmentValues) { storage.environment = environment }
}

public extension View {
    func environment<Object: Observable & AnyObject>(_ object: Object) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .environment(ObjectIdentifier(Object.self), object))
    }
}
