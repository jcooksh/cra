import WinSDK

public enum DarwinUptimeClock {
    case includingSleep, excludingSleep
}

public let CLOCK_MONOTONIC_RAW = DarwinUptimeClock.includingSleep
public let CLOCK_UPTIME_RAW = DarwinUptimeClock.excludingSleep

/// Darwin returns nanoseconds. Both Windows interrupt clocks count 100-nanosecond units
/// since boot, while the unbiased clock excludes time suspended or hibernating.
public func clock_gettime_nsec_np(_ clock: DarwinUptimeClock) -> UInt64 {
    var time: UInt64 = 0
    switch clock {
    case .includingSleep: QueryInterruptTimePrecise(&time)
    case .excludingSleep: QueryUnbiasedInterruptTimePrecise(&time)
    }
    return time * 100
}
