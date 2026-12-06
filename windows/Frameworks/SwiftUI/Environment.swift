import AppKit
import Foundation
import Observation

@preconcurrency @MainActor
public struct DismissAction {
    let dismiss: @MainActor () -> Void

    public func callAsFunction() { dismiss() }
}

public protocol EnvironmentKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

public struct EnvironmentValues {
    public var colorScheme = ColorScheme.light
    public var accessibilityReduceMotion = false
    public internal(set) var displayScale: CGFloat = 1
    public internal(set) var isEnabled = true
    public internal(set) var dismiss = DismissAction(dismiss: {})
    var objects: [ObjectIdentifier: AnyObject] = [:]
    var customValues: [ObjectIdentifier: Any] = [:]

    public subscript<Key: EnvironmentKey>(_ key: Key.Type) -> Key.Value {
        get { customValues[ObjectIdentifier(key)] as? Key.Value ?? key.defaultValue }
        set { customValues[ObjectIdentifier(key)] = newValue as Any }
    }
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
    func environment<Value>(_ key: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .environmentValue { $0[keyPath: key] = value })
    }

    func environment<Object: Observable & AnyObject>(_ object: Object) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .environment(ObjectIdentifier(Object.self), object))
    }
}


@dynamicMemberLookup
@propertyWrapper
public struct Bindable<Value: Observable & AnyObject> {
    public var wrappedValue: Value

    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }

    public var projectedValue: Self { self }

    public subscript<Member>(dynamicMember keyPath: ReferenceWritableKeyPath<Value, Member>) -> Binding<Member> {
        Binding(get: { wrappedValue[keyPath: keyPath] }, set: { wrappedValue[keyPath: keyPath] = $0 })
    }
}
