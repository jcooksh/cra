import WinSDK

public struct SecRandomRef: Sendable {
    private init() {}
}

public let kSecRandomDefault: SecRandomRef? = nil

public func SecRandomCopyBytes(_ random: SecRandomRef?, _ count: Int, _ bytes: UnsafeMutableRawPointer) -> Int32 {
    guard random == nil, let length = UInt32(exactly: count) else { return errSecParam }
    guard length > 0 else { return errSecSuccess }
    return BCryptGenRandom(nil, bytes.assumingMemoryBound(to: UInt8.self), length, ULONG(BCRYPT_USE_SYSTEM_PREFERRED_RNG))
}
