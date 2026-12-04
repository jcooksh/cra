import Foundation
import WinSDK

public enum DarwinUptimeClock {
    case includingSleep, excludingSleep, threadCPU
}

public let CLOCK_MONOTONIC_RAW = DarwinUptimeClock.includingSleep
public let CLOCK_UPTIME_RAW = DarwinUptimeClock.excludingSleep
public let CLOCK_THREAD_CPUTIME_ID = DarwinUptimeClock.threadCPU

/// Darwin returns nanoseconds. Both Windows interrupt clocks count 100-nanosecond units
/// since boot, while the unbiased clock excludes time suspended or hibernating.
public func clock_gettime_nsec_np(_ clock: DarwinUptimeClock) -> UInt64 {
    var time: UInt64 = 0
    switch clock {
    case .includingSleep: QueryInterruptTimePrecise(&time)
    case .excludingSleep: QueryUnbiasedInterruptTimePrecise(&time)
    case .threadCPU:
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user) else { return 0 }
        let kernelTicks = (UInt64(kernel.dwHighDateTime) << 32) | UInt64(kernel.dwLowDateTime)
        let userTicks = (UInt64(user.dwHighDateTime) << 32) | UInt64(user.dwLowDateTime)
        time = kernelTicks + userTicks
    }
    return time * 100
}

@discardableResult public func usleep(_ microseconds: UInt32) -> Int32 {
    Thread.sleep(forTimeInterval: Double(microseconds) / 1_000_000)
    return 0
}
