import WinSDK

public typealias os_unfair_lock = SRWLOCK
public typealias os_unfair_lock_t = UnsafeMutablePointer<os_unfair_lock>

public func os_unfair_lock_lock(_ lock: os_unfair_lock_t) {
    AcquireSRWLockExclusive(lock)
}

public func os_unfair_lock_unlock(_ lock: os_unfair_lock_t) {
    ReleaseSRWLockExclusive(lock)
}
