import Foundation
import WinSDK

public typealias os_unfair_lock = SRWLOCK
public typealias os_unfair_lock_t = UnsafeMutablePointer<os_unfair_lock>

public func os_unfair_lock_lock(_ lock: os_unfair_lock_t) {
    AcquireSRWLockExclusive(lock)
}

public func os_unfair_lock_unlock(_ lock: os_unfair_lock_t) {
    ReleaseSRWLockExclusive(lock)
}

public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    public init(initialState: State) {
        state = initialState
    }

    public func withLock<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}
