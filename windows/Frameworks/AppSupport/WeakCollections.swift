#if os(Windows)
import Foundation

/// A stable dictionary key even after ARC clears its weak reference. Cocoa
/// object personality compares NSObject values with hash/isEqual. Plain Swift
/// objects such as CraBrowser use reference identity.
private final class WeakObjectKey<Object: AnyObject>: Hashable {
    weak var object: Object?
    private let originalHash: Int

    init(_ object: Object) {
        self.object = object
        originalHash = (object as? NSObject)?.hash ?? ObjectIdentifier(object).hashValue
    }

    func hash(into hasher: inout Hasher) { hasher.combine(originalHash) }

    static func == (lhs: WeakObjectKey, rhs: WeakObjectKey) -> Bool {
        if lhs === rhs { return true }
        guard let a = lhs.object, let b = rhs.object else { return false }
        return a === b || (a as? NSObject)?.isEqual(b) == true
    }
}

private struct WeakObjectDictionary<Key: AnyObject, Value> {
    private var entries: [WeakObjectKey<Key>: Value] = [:]
    private var insertsSinceSweep = 0

    func value(for key: Key) -> Value? { entries[WeakObjectKey(key)] }

    mutating func store(_ value: Value, for key: Key) {
        if entries.updateValue(value, forKey: WeakObjectKey(key)) == nil {
            insertsSinceSweep += 1
            if insertsSinceSweep >= max(16, entries.count / 2) { removeExpiredKeys() }
        }
    }

    mutating func remove(_ key: Key) { entries.removeValue(forKey: WeakObjectKey(key)) }
    mutating func removeAll() { entries.removeAll(); insertsSinceSweep = 0 }

    mutating func liveKeys() -> [Key] {
        removeExpiredKeys()
        return entries.keys.compactMap(\.object)
    }

    private mutating func removeExpiredKeys() {
        entries = entries.filter { $0.key.object != nil }
        insertsSinceSweep = 0
    }
}

final class NSHashTable<Object: AnyObject> {
    private var storage = WeakObjectDictionary<Object, Void>()
    static func weakObjects() -> NSHashTable { NSHashTable() }
    var allObjects: [Object] { storage.liveKeys() }
    func add(_ object: Object) { storage.store((), for: object) }
    func contains(_ object: Object) -> Bool { storage.value(for: object) != nil }
    func remove(_ object: Object) { storage.remove(object) }
    func removeAllObjects() { storage.removeAll() }
}

final class NSMapTable<Key: AnyObject, Value: AnyObject> {
    private var storage = WeakObjectDictionary<Key, Value>()
    static func weakToStrongObjects() -> NSMapTable { NSMapTable() }
    func object(forKey key: Key) -> Value? { storage.value(for: key) }
    func setObject(_ value: Value?, forKey key: Key) {
        if let value { storage.store(value, for: key) }
    }
    func removeObject(forKey key: Key) { storage.remove(key) }
}
#endif
