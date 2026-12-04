import WinFileSupport
import ucrt

public typealias dirent = CraDirent
public let DT_DIR: Int32 = 4, DT_REG: Int32 = 8, DT_LNK: Int32 = 10, DT_UNKNOWN: Int32 = 0
public let MAXPATHLEN = Int32(CraMaxPath)
public let O_CLOEXEC = Int32(_O_NOINHERIT)
public let FD_CLOEXEC: Int32 = 1
public let F_GETFD = Int32(CraGetFD), F_SETFD = Int32(CraSetFD)
public let F_DUPFD_CLOEXEC = Int32(CraDupCloseExec), F_GETPATH = Int32(CraGetPath)

public func opendir(_ path: String) -> OpaquePointer? { path.withCString(craOpenDirectory) }
public func readdir(_ dir: OpaquePointer) -> UnsafeMutablePointer<dirent>? { craReadDirectory(dir) }
@discardableResult public func closedir(_ dir: OpaquePointer) -> Int32 { craCloseDirectory(dir) }

public func realpath(_ path: String, _ buffer: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let found = path.withCString(craRealPath) else { return nil }
    guard let buffer else { return found }
    defer { free(found) }
    guard strlen(found) < Int(MAXPATHLEN) else { return nil }
    return strcpy(buffer, found)
}

public func open(_ path: String, _ flags: Int32) -> Int32 { path.withCString { craOpenFile($0, flags) } }
public func fcntl(_ fd: Int32, _ op: Int32, _ value: Int32 = 0) -> Int32 { craDescriptorFlags(fd, op, value) }
public func fcntl(_ fd: Int32, _ op: Int32, _ path: UnsafeMutablePointer<CChar>) -> Int32 {
    op == F_GETPATH ? craDescriptorPath(fd, path) : -1
}
public func memmem(_ data: UnsafeRawPointer?, _ size: Int, _ needle: UnsafeRawPointer?, _ count: Int) -> UnsafeMutableRawPointer? {
    craMemMem(data, size, needle, count)
}
