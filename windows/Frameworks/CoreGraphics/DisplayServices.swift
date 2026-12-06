#if os(Windows)
import Foundation

public typealias CGDirectDisplayID = UInt32
public typealias CFUUID = NSUUID

public func CGMainDisplayID() -> CGDirectDisplayID { 0 }

public func CGDisplayIsBuiltin(_ display: CGDirectDisplayID) -> UInt32 { 0 }

/// Produces a stable UUID for a Windows display identifier.
public func CGDisplayCreateUUIDFromDisplayID(_ display: CGDirectDisplayID) -> Unmanaged<CFUUID>? {
    let hex = String(display, radix: 16, uppercase: true)
    let padded = String(repeating: "0", count: max(0, 8 - hex.count)) + hex
    guard let uuid = NSUUID(uuidString: "43726144-6973-4070-8000-0000\(padded)") else { return nil }
    return Unmanaged.passRetained(uuid)
}

public func CFUUIDCreateString(_ alloc: AnyObject?, _ uuid: CFUUID?) -> String? {
    uuid?.uuidString
}
#endif
