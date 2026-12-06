import WinSocketSupport
import ucrt

public typealias sa_family_t = UInt8
public typealias socklen_t = UInt32
public typealias sockaddr = CraSockAddr
public typealias sockaddr_un = CraSockAddrUn
public typealias timeval = CraTimeVal
public typealias addrinfo = CraAddrInfo

public let AF_UNIX: Int32 = 1
public let SOCK_STREAM: Int32 = 1
public let SOCK_DGRAM: Int32 = 2
public let SOL_SOCKET: Int32 = 0xffff
public let SOL_LOCAL: Int32 = 0
public let SO_REUSEADDR: Int32 = 0x0004
public let SO_SNDTIMEO: Int32 = 0x1005
public let SO_RCVTIMEO: Int32 = 0x1006
public let SO_NOSIGPIPE: Int32 = 0x1022
public let LOCAL_PEERPID: Int32 = 2
public let MSG_PEEK: Int32 = 0x2
public let MSG_DONTWAIT: Int32 = 0x80
public let SHUT_RD: Int32 = 0
public let SHUT_WR: Int32 = 1
public let SHUT_RDWR: Int32 = 2
public let NI_MAXHOST: Int32 = 1025
public let NI_NUMERICHOST: Int32 = 2

public func socket(_ domain: Int32, _ type: Int32, _ proto: Int32) -> Int32 {
    craSocketCreate(domain, type, proto)
}

public func bind(_ fd: Int32, _ address: UnsafePointer<sockaddr>?, _ length: socklen_t) -> Int32 {
    craSocketBind(fd, address, length)
}

public func connect(_ fd: Int32, _ address: UnsafePointer<sockaddr>?, _ length: socklen_t) -> Int32 {
    craSocketConnect(fd, address, length)
}

public func listen(_ fd: Int32, _ backlog: Int32) -> Int32 {
    craSocketListen(fd, backlog)
}

public func accept(_ fd: Int32, _ address: UnsafeMutablePointer<sockaddr>?, _ length: UnsafeMutablePointer<socklen_t>?) -> Int32 {
    craSocketAccept(fd, address, length)
}

public func recv(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ length: Int, _ flags: Int32) -> Int {
    guard length >= 0 else { errno = EINVAL; return -1 }
    return craSocketRecv(fd, buffer, length, flags)
}

public func send(_ fd: Int32, _ buffer: UnsafeRawPointer?, _ length: Int, _ flags: Int32) -> Int {
    guard length >= 0 else { errno = EINVAL; return -1 }
    return craSocketSend(fd, buffer, length, flags)
}

@discardableResult
public func shutdown(_ fd: Int32, _ how: Int32) -> Int32 {
    craSocketShutdown(fd, how)
}

@discardableResult
public func setsockopt(_ fd: Int32, _ level: Int32, _ option: Int32, _ value: UnsafeRawPointer?, _ length: socklen_t) -> Int32 {
    craSocketSetOpt(fd, level, option, value, length)
}

@discardableResult
public func getsockopt(_ fd: Int32, _ level: Int32, _ option: Int32, _ value: UnsafeMutableRawPointer?, _ length: UnsafeMutablePointer<socklen_t>?) -> Int32 {
    craSocketGetOpt(fd, level, option, value, length)
}

public func getpeereid(_ fd: Int32, _ euid: UnsafeMutablePointer<uid_t>?, _ egid: UnsafeMutablePointer<gid_t>?) -> Int32 {
    craSocketGetPeerEID(fd, euid, egid)
}

public func getaddrinfo(_ node: UnsafePointer<CChar>?, _ service: UnsafePointer<CChar>?, _ hints: UnsafePointer<addrinfo>?, _ result: UnsafeMutablePointer<UnsafeMutablePointer<addrinfo>?>?) -> Int32 {
    craGetAddrInfo(node, service, hints, result)
}

public func freeaddrinfo(_ list: UnsafeMutablePointer<addrinfo>?) {
    craFreeAddrInfo(list)
}

public func getnameinfo(_ sa: UnsafePointer<sockaddr>?, _ salen: socklen_t, _ host: UnsafeMutablePointer<CChar>?, _ hostlen: socklen_t, _ serv: UnsafeMutablePointer<CChar>?, _ servlen: socklen_t, _ flags: Int32) -> Int32 {
    craGetNameInfo(sa, salen, host, hostlen, serv, servlen, flags)
}
