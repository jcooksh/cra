#if os(Windows)
import CraProcessMetrics
import Foundation
import WinSDK

/// Supplies Windows process readings to the shared performance recorder. Chromium's
/// renderer and utility processes can be grandchildren of the Swift launcher.
struct PerfProcessSampler {
    private var helpers: [DWORD: (created: UInt64, role: CraHelperRole)] = [:]

    private struct Entry {
        var pid: DWORD
        var isHost: Bool
    }

    private static func childrenByParent() -> [DWORD: [Entry]] {
        let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
        guard let snapshot, snapshot != INVALID_HANDLE_VALUE else { return [:] }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout.size(ofValue: entry))
        var children: [DWORD: [Entry]] = [:]
        var found = Process32FirstW(snapshot, &entry)
        while found {
            let filename = withUnsafeBytes(of: &entry.szExeFile) { bytes in
                String(decoding: bytes.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
            }
            children[entry.th32ParentProcessID, default: []].append(
                Entry(pid: entry.th32ProcessID, isHost: filename.caseInsensitiveCompare("CraHost.exe") == .orderedSame))
            found = Process32NextW(snapshot, &entry)
        }
        return children
    }

    mutating func read() -> [PerfProcessReading] {
        let root = GetCurrentProcessId()
        let children = Self.childrenByParent()
        var pending: [(entry: Entry, parentCreated: UInt64)] = [(Entry(pid: root, isHost: false), 0)]
        var visited = Set<DWORD>()
        var readings: [PerfProcessReading] = []
        while let (entry, parentCreated) = pending.popLast() {
            guard visited.insert(entry.pid).inserted else { continue }
            var metrics = CraProcessMetricsReading()
            guard craReadProcessMetrics(entry.pid, &metrics) != 0, metrics.created >= parentCreated else { continue }
            let role: CraHelperRole
            if entry.pid == root { role = CraRoleBrowser }
            else if !entry.isHost { role = CraRoleUnknown }
            else if let cached = helpers[entry.pid], cached.created == metrics.created { role = cached.role }
            else {
                role = craChromiumProcessRole(entry.pid, metrics.created)
                if role != CraRoleUnknown { helpers[entry.pid] = (metrics.created, role) }
            }
            let kind: PerfProcessKind
            switch role {
            case CraRoleBrowser: kind = .browser
            case CraRoleRenderer: kind = .renderer
            case CraRoleGPU: kind = .gpu
            case CraRoleAudio, CraRoleUtility: kind = .utility
            default: kind = .other
            }
            // Windows exposes no per-process equivalent of Apple's package/interrupt wake count.
            readings.append(PerfProcessReading(pid: Int32(bitPattern: entry.pid), kind: kind, cpuNs: metrics.cpuNs,
                footprintBytes: metrics.footprint >= 0 ? metrics.footprint : nil,
                diskReadBytes: metrics.diskRead >= 0 ? metrics.diskRead : nil,
                diskWriteBytes: metrics.diskWrite >= 0 ? metrics.diskWrite : nil, wakeups: nil))
            for child in children[entry.pid] ?? [] { pending.append((child, metrics.created)) }
        }
        helpers = helpers.filter { visited.contains($0.key) }
        return readings
    }
}
#endif
