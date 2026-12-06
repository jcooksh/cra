// Supply the C runtime and the BSD address parsers used by the shared Swift code.
@_exported import ucrt
import WinSocketSupport

public typealias pid_t = Int32
public typealias useconds_t = UInt32

internal var errno: Int32 {
    get { ucrt._errno().pointee }
    set { _ = ucrt._set_errno(newValue) }
}

public typealias in_addr = CraIPv4Address
public typealias in6_addr = CraIPv6Address
public let AF_INET: Int32 = 2
public let AF_INET6: Int32 = 23

public func inet_aton(_ text: String, _ address: UnsafeMutablePointer<in_addr>) -> Int32 {
    guard !text.utf8.contains(0) else { return 0 }
    return text.withCString { craParseIPv4($0, address, 0) }
}

public func inet_pton(_ family: Int32, _ text: String, _ address: UnsafeMutablePointer<in_addr>) -> Int32 {
    guard family == AF_INET else { return -1 }
    guard !text.utf8.contains(0) else { return 0 }
    return text.withCString { craParseIPv4($0, address, 1) }
}

public func inet_pton(_ family: Int32, _ text: String, _ address: UnsafeMutablePointer<in6_addr>) -> Int32 {
    guard family == AF_INET6 else { return -1 }
    guard !text.utf8.contains(0) else { return 0 }
    return text.withCString { craParseIPv6($0, address) }
}
