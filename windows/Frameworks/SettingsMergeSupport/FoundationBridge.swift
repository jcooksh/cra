import Foundation

public struct JSONEncoder {
    public init() {}

    public func encode<Value: Encodable>(_ value: Value) throws -> Data {
        try Foundation.JSONEncoder().encode(value)
    }
}

public struct JSONDecoder {
    public init() {}

    public func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try Foundation.JSONDecoder().decode(type, from: data)
    }
}

public enum JSONSerialization {
    public static func jsonObject(with data: Data) throws -> Any {
        try Foundation.JSONSerialization.jsonObject(with: data)
    }

    public static func data(withJSONObject object: Any) throws -> Data {
        try Foundation.JSONSerialization.data(withJSONObject: object)
    }
}

@_cdecl("craSettingsFoundationEqual")
public func craSettingsFoundationEqual(_ lhs: UnsafeRawPointer, _ rhs: UnsafeRawPointer) -> Int32 {
    let first = Unmanaged<AnyObject>.fromOpaque(lhs).takeUnretainedValue()
    let second = Unmanaged<AnyObject>.fromOpaque(rhs).takeUnretainedValue()
    guard let object = first as? NSObject else { return -1 }
    return object.isEqual(second) ? 1 : 0
}
