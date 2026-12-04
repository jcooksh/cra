import Foundation

public typealias CFTypeRef = AnyObject

/// Equality of opaque CF type IDs is used when validating JSON values.
/// Foundation's NSNumber booleans are singletons; 0 and 1 compare equal to
/// them by value. Normalize other numeric subclasses to the one number ID.
public struct CFTypeID: Hashable {
    fileprivate let identity: ObjectIdentifier
    fileprivate init(_ type: AnyClass) { identity = ObjectIdentifier(type) }
}

public func CFGetTypeID(_ object: CFTypeRef) -> CFTypeID {
    if let number = object as? NSNumber {
        if number === NSNumber(value: true) || number === NSNumber(value: false) {
            return CFBooleanGetTypeID()
        }
        return CFTypeID(NSNumber.self)
    }
    return CFTypeID(type(of: object))
}

public func CFBooleanGetTypeID() -> CFTypeID {
    CFTypeID(type(of: NSNumber(value: true)))
}
