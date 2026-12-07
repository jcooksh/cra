import WinFileSupport
import WinSocketSupport
import ucrt

public typealias dirent = CraDirent
public typealias mode_t = UInt16
public typealias uid_t = Int16
public typealias gid_t = Int16

public let DT_DIR: Int32 = 4, DT_REG: Int32 = 8, DT_LNK: Int32 = 10, DT_UNKNOWN: Int32 = 0
public let MAXPATHLEN = Int32(CraMaxPath)

public let S_IFMT: mode_t   = 0o170000
public let S_IFIFO: mode_t  = 0o010000
public let S_IFCHR: mode_t  = 0o020000
public let S_IFDIR: mode_t  = 0o040000
public let S_IFBLK: mode_t  = 0o060000
public let S_IFREG: mode_t  = 0o100000
public let S_IFLNK: mode_t  = 0o120000
public let S_IFSOCK: mode_t = 0o140000

public let O_CLOEXEC = Int32(_O_NOINHERIT)
public let O_NONBLOCK = Int32(CraOpenNonBlock)
public let O_NOFOLLOW = Int32(CraOpenNoFollow)
public let O_DIRECTORY = Int32(CraOpenDirectory)
public let O_EVTONLY = Int32(CraOpenEvtonly)

public let FD_CLOEXEC: Int32 = 1
public let F_GETFD = Int32(CraGetFD), F_SETFD = Int32(CraSetFD)
public let F_DUPFD_CLOEXEC = Int32(CraDupCloseExec), F_GETPATH = Int32(CraGetPath)
public let F_GETFL = Int32(CraGetFL), F_SETFL = Int32(CraSetFL)
public let F_SETNOSIGPIPE: Int32 = 73

public let AT_FDCWD: Int32 = -2
public let AT_SYMLINK_NOFOLLOW: Int32 = 0x0020
public let AT_REMOVEDIR: Int32 = 0x0080

public let LOCK_SH: Int32 = 1
public let LOCK_EX: Int32 = 2
public let LOCK_NB: Int32 = 4
public let LOCK_UN: Int32 = 8

public let UF_HIDDEN: Int32 = 0x00008000

extension ucrt.stat {
    public var st_atimespec: timespec { timespec(tv_sec: st_atime, tv_nsec: 0) }
    public var st_mtimespec: timespec { timespec(tv_sec: st_mtime, tv_nsec: 0) }
    public var st_ctimespec: timespec { timespec(tv_sec: st_ctime, tv_nsec: 0) }
    public var st_flags: UInt32 { 0 }
}

public func getuid() -> uid_t { 0 }

private func isAbsoluteWindowsPath(_ path: String) -> Bool {
    if path.hasPrefix("/") || path.hasPrefix("\\") { return true }
    let bytes = Array(path.utf8)
    return bytes.count >= 2 && bytes[1] == UInt8(ascii: ":")
}

private func resolveAtPath(_ dirfd: Int32, _ path: String) -> String? {
    if isAbsoluteWindowsPath(path) || dirfd == AT_FDCWD { return path }
    var buffer = [CChar](repeating: 0, count: Int(CraMaxPath))
    guard craDescriptorPath(dirfd, &buffer) == 0 else {
        errno = EBADF
        return nil
    }
    let base = String(cString: buffer)
    if path == "." || path.isEmpty { return base }
    if base.hasSuffix("\\") || base.hasSuffix("/") { return base + path }
    return base + "\\" + path
}

public func opendir(_ path: String) -> OpaquePointer? { path.withCString(craOpenDirectory) }
public func readdir(_ dir: OpaquePointer) -> UnsafeMutablePointer<dirent>? { craReadDirectory(dir) }
@discardableResult public func closedir(_ dir: OpaquePointer) -> Int32 { craCloseDirectory(dir) }

public func fdopendir(_ fd: Int32) -> OpaquePointer? {
    var buffer = [CChar](repeating: 0, count: Int(CraMaxPath))
    guard craDescriptorPath(fd, &buffer) == 0 else {
        errno = EBADF
        return nil
    }
    guard let dir = craOpenDirectory(&buffer) else { return nil }
    _ = close(fd)
    return dir
}

public func realpath(_ path: String, _ buffer: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let found = path.withCString(craRealPath) else { return nil }
    guard let buffer else { return found }
    defer { free(found) }
    guard strlen(found) < Int(MAXPATHLEN) else { return nil }
    return strcpy(buffer, found)
}

public func open(_ path: String, _ flags: Int32) -> Int32 {
    open(path, flags, 0o666)
}

public func open(_ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 {
    path.withCString { craOpenFileEx($0, flags, mode) }
}

public func openat(_ dirfd: Int32, _ path: String, _ flags: Int32, _ mode: mode_t = 0o666) -> Int32 {
    guard let full = resolveAtPath(dirfd, path) else { return -1 }
    return open(full, flags, mode)
}

@discardableResult public func mkdir(_ path: String, _ mode: mode_t) -> Int32 {
    _ = mode
    return path.withCString(craMkdir)
}

@discardableResult public func mkdirat(_ dirfd: Int32, _ path: String, _ mode: mode_t) -> Int32 {
    guard let full = resolveAtPath(dirfd, path) else { return -1 }
    return mkdir(full, mode)
}

@discardableResult public func unlinkat(_ dirfd: Int32, _ path: String, _ flags: Int32) -> Int32 {
    guard let full = resolveAtPath(dirfd, path) else { return -1 }
    return full.withCString { craUnlinkPath($0, (flags & AT_REMOVEDIR) != 0 ? 1 : 0) }
}

@discardableResult public func renameat(_ olddirfd: Int32, _ oldpath: String, _ newdirfd: Int32, _ newpath: String) -> Int32 {
    guard let from = resolveAtPath(olddirfd, oldpath), let to = resolveAtPath(newdirfd, newpath) else { return -1 }
    return from.withCString { oldC in to.withCString { newC in craRenamePath(oldC, newC) } }
}

public func lstat(_ path: String, _ buffer: UnsafeMutablePointer<ucrt.stat>?) -> Int32 {
    var reparseTag: UInt32 = 0
    let status = path.withCString { craInspectReparsePoint($0, &reparseTag) }
    if status < 0 { return -1 }
    if status > 0 {
        if let buffer {
            var info = ucrt.stat()
            info.st_mode = reparseTag == 0x80000023 ? (S_IFSOCK | 0o600) : (S_IFLNK | 0o777)
            info.st_nlink = 1
            buffer.pointee = info
        }
        return 0
    }
    return path.withCString { craStatPath($0, buffer, MemoryLayout<ucrt.stat>.size) }
}

public func fstatat(_ dirfd: Int32, _ path: String, _ buffer: UnsafeMutablePointer<ucrt.stat>?, _ flags: Int32) -> Int32 {
    guard let full = resolveAtPath(dirfd, path) else { return -1 }
    if (flags & AT_SYMLINK_NOFOLLOW) != 0 { return lstat(full, buffer) }
    return full.withCString { craStatPath($0, buffer, MemoryLayout<ucrt.stat>.size) }
}

@discardableResult public func fsync(_ fd: Int32) -> Int32 { craFsync(fd) }
@discardableResult public func fchmod(_ fd: Int32, _ mode: mode_t) -> Int32 { craFchmod(fd, mode) }
@discardableResult public func flock(_ fd: Int32, _ operation: Int32) -> Int32 { craFlock(fd, operation) }

@discardableResult public func read(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    guard count >= 0 else { errno = EINVAL; return -1 }
    if craSocketIsKnown(fd) != 0 {
        return craSocketRecv(fd, buffer, count, 0)
    }
    let clamped = UInt32(min(count, Int(Int32.max)))
    return Int(ucrt._read(fd, buffer, clamped))
}

@discardableResult public func write(_ fd: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
    guard count >= 0 else { errno = EINVAL; return -1 }
    if craSocketIsKnown(fd) != 0 {
        return craSocketSend(fd, buffer, count, 0)
    }
    let clamped = UInt32(min(count, Int(Int32.max)))
    return Int(ucrt._write(fd, buffer, clamped))
}

// Exposed as a function-typed property rather than a `func` so Swift's overload
// ranking unambiguously prefers Darwin's socket-aware `close` over `ucrt.close(_: Int32) -> Int32`
// for both unqualified `close(fd)` and qualified `Darwin.close(fd)` calls.
public var close: @Sendable (Int32) -> Int32 {
    { fd in
        if craSocketIsKnown(fd) != 0 {
            return craSocketClose(fd)
        }
        return ucrt._close(fd)
    }
}

public func fcntl(_ fd: Int32, _ op: Int32, _ value: Int32 = 0) -> Int32 {
    if op == F_SETNOSIGPIPE { return 0 }
    if craSocketIsKnown(fd) != 0 {
        switch op {
        case F_GETFD: return craSocketGetFD(fd)
        case F_SETFD: return craSocketSetFD(fd, (value & FD_CLOEXEC) != 0 ? 1 : 0)
        case F_GETFL:
            let nonBlock = craSocketGetNonBlock(fd)
            return nonBlock < 0 ? -1 : (nonBlock != 0 ? O_NONBLOCK : 0)
        case F_SETFL:
            return craSocketSetNonBlock(fd, (value & O_NONBLOCK) != 0 ? 1 : 0)
        default:
            errno = EINVAL
            return -1
        }
    }
    return craDescriptorFlags(fd, op, value)
}

public func fcntl(_ fd: Int32, _ op: Int32, _ path: UnsafeMutablePointer<CChar>) -> Int32 {
    op == F_GETPATH ? craDescriptorPath(fd, path) : -1
}

@discardableResult
public func setxattr(_ path: String, _ name: String, _ value: UnsafeRawPointer?, _ size: Int, _ position: UInt32, _ options: Int32) -> Int32 {
    _ = (path, name, value, size, position, options)
    errno = ENOTSUP
    return -1
}

public func memmem(_ data: UnsafeRawPointer?, _ size: Int, _ needle: UnsafeRawPointer?, _ count: Int) -> UnsafeMutableRawPointer? {
    craMemMem(data, size, needle, count)
}
