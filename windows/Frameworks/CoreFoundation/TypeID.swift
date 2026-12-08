import Foundation

public typealias CFTypeRef = AnyObject
public typealias CFArray = NSArray
public typealias CFDictionary = [String: Any]
public typealias CFData = NSData
public typealias CFBoolean = NSNumber
public typealias CFURL = URL

public let kCFBooleanTrue: CFBoolean = NSNumber(value: true)
public let kCFBooleanFalse: CFBoolean = NSNumber(value: false)

/// Equality of opaque CF type IDs is used when validating JSON values.
/// Foundation's NSNumber booleans are singletons; 0 and 1 compare equal to
/// them by value. Normalize other numeric subclasses to the one number ID.
public struct CFTypeID: Hashable {
    fileprivate let identity: ObjectIdentifier
    fileprivate init(_ type: AnyClass) { identity = ObjectIdentifier(type) }
}

public func CFGetTypeID(_ object: CFTypeRef) -> CFTypeID {
    if let number = object as? NSNumber {
        if number === kCFBooleanTrue || number === kCFBooleanFalse {
            return CFBooleanGetTypeID()
        }
        return CFTypeID(NSNumber.self)
    }
    return CFTypeID(type(of: object))
}

public func CFBooleanGetTypeID() -> CFTypeID {
    CFTypeID(type(of: kCFBooleanTrue))
}

public func CFEqual<T: Equatable>(_ cf1: T, _ cf2: T) -> Bool {
    cf1 == cf2
}

public func CFEqual(_ cf1: Any?, _ cf2: Any?) -> Bool {
    switch (cf1, cf2) {
    case (nil, nil):
        return true
    case (nil, _), (_, nil):
        return false
    case (let lhs as NSObject, let rhs as NSObject):
        return lhs.isEqual(rhs)
    case (let lhs as AnyObject, let rhs as AnyObject):
        return lhs === rhs
    default:
        return false
    }
}
