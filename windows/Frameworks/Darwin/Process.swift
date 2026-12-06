import WinFileSupport
import ucrt

// MARK: - Signals, Processes & posix_spawn

public let SIGKILL: Int32 = 9
public let WNOHANG: Int32 = 1
public let POSIX_SPAWN_CLOEXEC_DEFAULT: Int32 = 0x4000

public typealias posix_spawn_file_actions_t = UnsafeMutableRawPointer
public typealias posix_spawnattr_t = UnsafeMutableRawPointer

public var environ: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>? { nil }

private final class SpawnFileActionsBox {
    var stdoutNull = false
    var stderrNull = false
}

private final class SpawnAttrBox {
    var flags: Int16 = 0
}

@discardableResult
public func posix_spawn_file_actions_init(_ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>?) -> Int32 {
    guard let actions else { return EINVAL }
    actions.pointee = Unmanaged.passRetained(SpawnFileActionsBox()).toOpaque()
    return 0
}

@discardableResult
public func posix_spawn_file_actions_destroy(_ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>?) -> Int32 {
    guard let actions, let raw = actions.pointee else { return 0 }
    Unmanaged<SpawnFileActionsBox>.fromOpaque(raw).release()
    actions.pointee = nil
    return 0
}

@discardableResult
public func posix_spawn_file_actions_addopen(_ actions: UnsafeMutablePointer<posix_spawn_file_actions_t?>?, _ fd: Int32, _ path: String, _ oflag: Int32, _ mode: mode_t) -> Int32 {
    _ = (oflag, mode)
    guard let raw = actions?.pointee else { return EINVAL }
    let box = Unmanaged<SpawnFileActionsBox>.fromOpaque(raw).takeUnretainedValue()
    if path == "/dev/null" || path.lowercased() == "nul" {
        if fd == 1 { box.stdoutNull = true }
        if fd == 2 { box.stderrNull = true }
    }
    return 0
}

@discardableResult
public func posix_spawnattr_init(_ attr: UnsafeMutablePointer<posix_spawnattr_t?>?) -> Int32 {
    guard let attr else { return EINVAL }
    attr.pointee = Unmanaged.passRetained(SpawnAttrBox()).toOpaque()
    return 0
}

@discardableResult
public func posix_spawnattr_destroy(_ attr: UnsafeMutablePointer<posix_spawnattr_t?>?) -> Int32 {
    guard let attr, let raw = attr.pointee else { return 0 }
    Unmanaged<SpawnAttrBox>.fromOpaque(raw).release()
    attr.pointee = nil
    return 0
}

@discardableResult
public func posix_spawnattr_setflags(_ attr: UnsafeMutablePointer<posix_spawnattr_t?>?, _ flags: Int16) -> Int32 {
    guard let raw = attr?.pointee else { return EINVAL }
    let box = Unmanaged<SpawnAttrBox>.fromOpaque(raw).takeUnretainedValue()
    box.flags = flags
    return 0
}

public func posix_spawn(
    _ pid: UnsafeMutablePointer<pid_t>?,
    _ path: String,
    _ file_actions: UnsafePointer<posix_spawn_file_actions_t?>?,
    _ attrp: UnsafePointer<posix_spawnattr_t?>?,
    _ argv: UnsafePointer<UnsafeMutablePointer<CChar>?>?,
    _ envp: UnsafePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    _ = (attrp, envp)
    var stdoutNull: Int32 = 0
    var stderrNull: Int32 = 0
    if let raw = file_actions?.pointee {
        let box = Unmanaged<SpawnFileActionsBox>.fromOpaque(raw).takeUnretainedValue()
        stdoutNull = box.stdoutNull ? 1 : 0
        stderrNull = box.stderrNull ? 1 : 0
    }
    return path.withCString { cPath in
        craSpawnProcess(cPath, argv, stdoutNull, stderrNull, pid)
    }
}

@discardableResult
public func waitpid(_ pid: pid_t, _ status: UnsafeMutablePointer<Int32>?, _ options: Int32) -> pid_t {
    craWaitPid(pid, status, (options & WNOHANG) != 0 ? 1 : 0)
}

@discardableResult
public func kill(_ pid: pid_t, _ sig: Int32) -> Int32 {
    craKillProcess(pid, sig)
}

// MARK: - sysctl & libproc

public let CTL_KERN: Int32 = 1
public let KERN_PROC: Int32 = 14
public let KERN_PROC_PID: Int32 = 1

public struct eproc {
    public var e_ppid: pid_t = 0
    public init() {}
}

public struct kinfo_proc {
    public var kp_eproc = eproc()
    public init() {}
}

@discardableResult
public func sysctl(
    _ name: UnsafeMutablePointer<Int32>?,
    _ namelen: UInt32,
    _ oldp: UnsafeMutableRawPointer?,
    _ oldlenp: UnsafeMutablePointer<Int>?,
    _ newp: UnsafeMutableRawPointer?,
    _ newlen: Int
) -> Int32 {
    _ = (newp, newlen)
    guard let name, namelen >= 4, name[0] == CTL_KERN, name[1] == KERN_PROC, name[2] == KERN_PROC_PID else {
        errno = ENOENT
        return -1
    }
    let pid = name[3]
    let ppid = craParentPid(pid)
    guard ppid >= 0 else { errno = ESRCH; return -1 }
    let needed = MemoryLayout<kinfo_proc>.stride
    if let oldp, let oldlenp {
        guard oldlenp.pointee >= needed else { errno = ENOMEM; return -1 }
        var info = kinfo_proc()
        info.kp_eproc.e_ppid = ppid
        oldp.assumingMemoryBound(to: kinfo_proc.self).pointee = info
        oldlenp.pointee = needed
    } else if let oldlenp {
        oldlenp.pointee = needed
    }
    return 0
}

@discardableResult
public func sysctlbyname(
    _ name: String,
    _ oldp: UnsafeMutableRawPointer?,
    _ oldlenp: UnsafeMutablePointer<Int>?,
    _ newp: UnsafeMutableRawPointer?,
    _ newlen: Int
) -> Int32 {
    _ = (newp, newlen)
    guard name == "hw.model" else {
        errno = ENOENT
        return -1
    }
    let bytes = Array("Windows".utf8) + [0]
    guard let oldlenp else { errno = EINVAL; return -1 }
    if let oldp {
        let count = min(oldlenp.pointee, bytes.count)
        if count > 0 {
            _ = bytes.withUnsafeBytes { memcpy(oldp, $0.baseAddress, count) }
        }
        oldlenp.pointee = count
    } else {
        oldlenp.pointee = bytes.count
    }
    return 0
}

public let PROC_PPID_ONLY: Int32 = 6
public let PROC_PIDVNODEPATHINFO: Int32 = 9

public typealias vnode_info_path = CraVnodeInfoPath
public typealias proc_vnodepathinfo = CraProcVnodePathInfo

public func proc_pidpath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: UInt32) -> Int32 {
    guard let buffer, buffersize > 0 else { return 0 }
    return craProcessPath(pid, buffer.assumingMemoryBound(to: CChar.self), buffersize)
}

public func proc_listchildpids(_ ppid: pid_t, _ buffer: UnsafeMutableRawPointer?, _ buffersize: Int32) -> Int32 {
    guard let buffer, buffersize > 0 else { return 0 }
    let capacity = buffersize / Int32(MemoryLayout<pid_t>.size)
    return craListChildPids(ppid, buffer.assumingMemoryBound(to: pid_t.self), capacity)
}

public func proc_listpids(_ type: UInt32, _ typeinfo: UInt32, _ buffer: UnsafeMutableRawPointer?, _ buffersize: Int32) -> Int32 {
    guard type == UInt32(PROC_PPID_ONLY), let buffer, buffersize > 0 else { return 0 }
    let capacity = buffersize / Int32(MemoryLayout<pid_t>.size)
    let count = craListChildPids(Int32(bitPattern: typeinfo), buffer.assumingMemoryBound(to: pid_t.self), capacity)
    return count * Int32(MemoryLayout<pid_t>.size)
}

public func proc_pidinfo(_ pid: Int32, _ flavor: Int32, _ arg: UInt64, _ buffer: UnsafeMutableRawPointer?, _ buffersize: Int32) -> Int32 {
    _ = (pid, flavor, arg, buffer, buffersize)
    return 0
}

// MARK: - Dynamic Loading (dlopen / dlsym / dlclose)

public let RTLD_LAZY: Int32 = 0x1
public let RTLD_NOW: Int32 = 0x2
public let RTLD_LOCAL: Int32 = 0x4
public let RTLD_GLOBAL: Int32 = 0x8
public let RTLD_DEFAULT = UnsafeMutableRawPointer(bitPattern: -2)
public let RTLD_SELF = UnsafeMutableRawPointer(bitPattern: -3)

public func dlopen(_ path: UnsafePointer<CChar>?, _ mode: Int32) -> UnsafeMutableRawPointer? {
    _ = mode
    return craDLOpen(path)
}

public func dlsym(_ handle: UnsafeMutableRawPointer?, _ symbol: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    craDLSym(handle, symbol)
}

@discardableResult
public func dlclose(_ handle: UnsafeMutableRawPointer?) -> Int32 {
    craDLClose(handle)
}
