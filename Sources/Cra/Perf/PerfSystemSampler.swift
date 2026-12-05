import Foundation
#if os(Windows)
import WinSDK
import Dispatch
#else
import Darwin
#endif

/// System-wide samples use the same recorder, intervals, and report fields on both platforms.
struct PerfSystemSampler {
    private var previousTicks: [UInt64]?
    private var freeDisk: (bytes: Int64?, at: UInt64) = (nil, 0)

    mutating func read(dataFolder: URL) -> PerfSystemSample {
        let now = Perf.now()
        // The volume's free space changes slowly and costs a file-system call: once a minute.
        if freeDisk.at == 0 || now &- freeDisk.at > 60_000_000_000 {
            // Foundation's "important usage" capacity asks storage policy about reclaimable
            // space (6–18 ms CPU here). The recorder needs free space, not a purge estimate.
            // statfs reads the volume's available blocks directly, in a few microseconds.
            freeDisk = (Self.availableDisk(dataFolder), now)
        }
        #if os(Windows)
        let thermal = "unknown" // Windows does not publish the macOS thermal severity scale.
        var power = SYSTEM_POWER_STATUS()
        let lowPower = GetSystemPowerStatus(&power) && power.SystemStatusFlag == 1
        #else
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        #endif
        return PerfSystemSample(cpuPct: cpu(), memoryPressure: PerfSystemSample.pressure(level: Self.pressureLevel()),
                                thermalState: thermal, lowPowerMode: lowPower,
                                freeDiskBytes: freeDisk.bytes)
    }

    static func availableDisk(_ folder: URL) -> Int64? {
        #if os(Windows)
        var available = ULARGE_INTEGER()
        guard GetDiskFreeSpaceExW(Array(folder.path.utf16) + [0], &available, nil, nil) else { return nil }
        return Int64(clamping: available.QuadPart)
        #else
        var info = statfs()
        guard statfs(folder.path, &info) == 0, info.f_bsize > 0 else { return nil }
        let bytes = info.f_bavail.multipliedReportingOverflow(by: UInt64(info.f_bsize))
        guard !bytes.overflow else { return nil }
        return Int64(clamping: bytes.partialValue)
        #endif
    }

    /// All cores' user, system, idle and nice ticks since boot; busy share since the last call.
    private mutating func cpu() -> Double? {
        #if os(Windows)
        guard let ticks = Self.allProcessorTicks() else { return nil }
        #else
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        let ticks = [UInt64(t.0), UInt64(t.1), UInt64(t.2), UInt64(t.3)]   // user, system, idle, nice
        #endif
        defer { previousTicks = ticks }
        guard let p = previousTicks else { return nil }
        let d = zip(ticks, p).map { $0 >= $1 ? $0 - $1 : 0 }
        let total = d.reduce(0, +)
        guard total > 0 else { return nil }
        return Double(total - d[2]) / Double(total) * 100
    }

    static func pressureLevel() -> Int32? {
        #if os(Windows)
        // Windows exposes low/high resource notifications with an intermediate range.
        func signaled(_ kind: MEMORY_RESOURCE_NOTIFICATION_TYPE) -> Bool? {
            guard let handle = CreateMemoryResourceNotification(kind) else { return nil }
            defer { CloseHandle(handle) }
            var state = WindowsBool(false)
            guard QueryMemoryResourceNotification(handle, &state) else { return nil }
            return state.boolValue
        }
        guard let low = signaled(LowMemoryResourceNotification) else { return nil }
        if low { return 4 }
        guard let high = signaled(HighMemoryResourceNotification) else { return nil }
        return high ? 1 : 2
        #else
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
        #endif
    }
}

#if os(Windows)
private extension PerfSystemSampler {
    // Published only after the worker signals its semaphore.
    final class GroupSample: @unchecked Sendable { var ticks: [UInt64]? }

    static func allProcessorTicks() -> [UInt64]? {
        @Sendable func ticks(_ time: FILETIME) -> UInt64 {
            (UInt64(time.dwHighDateTime) << 32) | UInt64(time.dwLowDateTime)
        }
        @Sendable func read() -> (user: UInt64, system: UInt64, idle: UInt64)? {
            var idle = FILETIME(), kernel = FILETIME(), user = FILETIME()
            guard GetSystemTimes(&idle, &kernel, &user), ticks(kernel) >= ticks(idle) else { return nil }
            return (ticks(user), ticks(kernel) - ticks(idle), ticks(idle))
        }
        // GetSystemTimes only covers the calling thread’s primary processor group.
        let groups = GetActiveProcessorGroupCount()
        if groups == 1, let sample = read() { return [sample.user, sample.system, sample.idle] }
        guard groups > 1 else { return nil }
        // On Windows 11 an ordinary thread may span groups. Changing its primary
        // group can narrow its affinity permanently. Sample on a short-lived thread.
        let result = GroupSample()
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { finished.signal() }
            let thread = GetCurrentThread()
            var total: [UInt64] = [0, 0, 0]
            for group in 0..<groups {
                let count = Int(GetActiveProcessorCount(group))
                guard count > 0, count <= UInt.bitWidth else { return }
                var groupAffinity = GROUP_AFFINITY()
                groupAffinity.Group = group
                groupAffinity.Mask = KAFFINITY.max >> (KAFFINITY.bitWidth - count)
                guard SetThreadGroupAffinity(thread, &groupAffinity, nil), let sample = read() else { return }
                total[0] += sample.user
                total[1] += sample.system
                total[2] += sample.idle
            }
            result.ticks = total
        }
        finished.wait()
        return result.ticks
    }
}
#endif
