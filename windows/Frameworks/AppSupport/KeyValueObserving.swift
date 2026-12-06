#if os(Windows)
import AppKit
import Foundation

public enum NSKeyValueChange: UInt, Sendable {
    case setting = 1
    case insertion = 2
    case removal = 3
    case replacement = 4
}

public struct NSKeyValueObservingOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let new = NSKeyValueObservingOptions(rawValue: 0x01)
    public static let old = NSKeyValueObservingOptions(rawValue: 0x02)
    public static let initial = NSKeyValueObservingOptions(rawValue: 0x04)
    public static let prior = NSKeyValueObservingOptions(rawValue: 0x08)
}

public struct NSKeyValueObservedChange<Value> {
    public let kind: NSKeyValueChange
    public let newValue: Value?
    public let oldValue: Value?
    public let indexes: IndexSet?
    public let isPrior: Bool

    public init(
        kind: NSKeyValueChange = .setting,
        newValue: Value? = nil,
        oldValue: Value? = nil,
        indexes: IndexSet? = nil,
        isPrior: Bool = false
    ) {
        self.kind = kind
        self.newValue = newValue
        self.oldValue = oldValue
        self.indexes = indexes
        self.isPrior = isPrior
    }
}

public final class NSKeyValueObservation: NSObject {
    private let lock = NSLock()
    private var onInvalidate: (() -> Void)?

    public init(onInvalidate: (() -> Void)? = nil) {
        self.onInvalidate = onInvalidate
        super.init()
    }

    public func invalidate() {
        let cleanup: (() -> Void)? = lock.withLock {
            let fn = onInvalidate
            onInvalidate = nil
            return fn
        }
        cleanup?()
    }

    deinit {
        invalidate()
    }
}

public protocol _KeyValueCodingAndObserving: AnyObject {}
extension NSObject: _KeyValueCodingAndObserving {}

private final class UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

private final class WeakBox<Object: AnyObject>: @unchecked Sendable {
    weak var object: Object?
    init(_ object: Object) { self.object = object }
}

@MainActor
private func isApplicationEffectiveAppearanceKeyPath(_ keyPath: AnyKeyPath) -> Bool {
    keyPath == \NSApplication.effectiveAppearance
}

extension _KeyValueCodingAndObserving {
    public func observe<Value>(
        _ keyPath: KeyPath<Self, Value>,
        options: NSKeyValueObservingOptions = [],
        changeHandler: @escaping (Self, NSKeyValueObservedChange<Value>) -> Void
    ) -> NSKeyValueObservation {
        if options.contains(.initial) {
            let initial = NSKeyValueObservedChange<Value>(
                kind: .setting,
                newValue: options.contains(.new) ? self[keyPath: keyPath] : nil
            )
            changeHandler(self, initial)
        }

        if let app = self as? NSApplication, Thread.isMainThread {
            let observesAppearance = MainActor.assumeIsolated {
                isApplicationEffectiveAppearanceKeyPath(keyPath)
            }
            if observesAppearance {
                let targetBox = WeakBox(self)
                let handlerBox = UncheckedBox(changeHandler)
                let keyPathBox = UncheckedBox(keyPath)
                let token = NotificationCenter.default.addObserver(
                    forName: NSApplication.appearanceDidChangeNotification,
                    object: app,
                    queue: nil
                ) { _ in
                    guard let object = targetBox.object else { return }
                    let change = NSKeyValueObservedChange<Value>(
                        kind: .setting,
                        newValue: options.contains(.new) ? object[keyPath: keyPathBox.value] : nil
                    )
                    handlerBox.value(object, change)
                }
                return NSKeyValueObservation {
                    NotificationCenter.default.removeObserver(token)
                }
            }
        }

        return NSKeyValueObservation()
    }
}

private final class WeakObjectKVCKey: Hashable {
    weak var object: AnyObject?
    private let id: ObjectIdentifier

    init(_ object: AnyObject) {
        self.object = object
        self.id = ObjectIdentifier(object)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func == (lhs: WeakObjectKVCKey, rhs: WeakObjectKVCKey) -> Bool {
        lhs.id == rhs.id && lhs.object != nil && rhs.object != nil && lhs.object === rhs.object
    }
}

private final class KeyValueStorage: @unchecked Sendable {
    static let shared = KeyValueStorage()

    private let lock = NSLock()
    private var table: [WeakObjectKVCKey: [String: Any]] = [:]
    private var writesSinceSweep = 0

    func value(forKey key: String, on object: AnyObject) -> Any? {
        lock.withLock { table[WeakObjectKVCKey(object)]?[key] }
    }

    func setValue(_ value: Any?, forKey key: String, on object: AnyObject) {
        lock.withLock {
            let k = WeakObjectKVCKey(object)
            var dict = table[k] ?? [:]
            if let value {
                dict[key] = value
                table[k] = dict
            } else {
                dict.removeValue(forKey: key)
                if dict.isEmpty { table.removeValue(forKey: k) } else { table[k] = dict }
            }
            writesSinceSweep += 1
            if writesSinceSweep >= max(32, table.count / 2) {
                table = table.filter { $0.key.object != nil }
                writesSinceSweep = 0
            }
        }
    }
}

extension NSObject {
    public func value(forKey key: String) -> Any? {
        KeyValueStorage.shared.value(forKey: key, on: self)
    }

    public func setValue(_ value: Any?, forKey key: String) {
        KeyValueStorage.shared.setValue(value, forKey: key, on: self)
    }

    public func value(forKeyPath keyPath: String) -> Any? {
        KeyValueStorage.shared.value(forKey: keyPath, on: self)
    }

    public func setValue(_ value: Any?, forKeyPath keyPath: String) {
        KeyValueStorage.shared.setValue(value, forKey: keyPath, on: self)
    }

    @discardableResult
    public func perform(_ aSelector: Selector!) -> Unmanaged<AnyObject>? {
        guard let aSelector else { return nil }
        _ = aSelector.perform(on: self, sender: nil)
        return nil
    }

    @discardableResult
    public func perform(_ aSelector: Selector!, with object: Any!) -> Unmanaged<AnyObject>? {
        guard let aSelector else { return nil }
        let sender = object.flatMap { $0 as? AnyObject }
        _ = aSelector.perform(on: self, sender: sender)
        return nil
    }

    @discardableResult
    public func perform(_ aSelector: Selector!, with object1: Any!, with object2: Any!) -> Unmanaged<AnyObject>? {
        guard let aSelector else { return nil }
        let sender = object1.flatMap { $0 as? AnyObject }
        _ = aSelector.perform(on: self, sender: sender)
        return nil
    }

    public func method(for aSelector: Selector!) -> OpaquePointer? {
        nil
    }
}

extension RunLoop {
    public func perform(
        _ aSelector: Selector,
        target: Any,
        argument arg: Any?,
        order: Int,
        modes: [RunLoop.Mode]
    ) {
        let targetBox = UncheckedBox(target)
        let argBox = UncheckedBox(arg)
        let selectorBox = UncheckedBox(aSelector)
        perform(inModes: modes) {
            guard let object = targetBox.value as? AnyObject else { return }
            let sender = argBox.value.flatMap { $0 as? AnyObject }
            _ = selectorBox.value.perform(on: object, sender: sender)
        }
    }
}
#endif
