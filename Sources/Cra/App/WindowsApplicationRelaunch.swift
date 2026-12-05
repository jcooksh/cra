#if os(Windows)
import Foundation
import WinSDK

struct WindowsApplicationRelaunch {
    static let option = "--cra-wait-for-host="

    let pid: DWORD
    let creation: UInt64

    init?() {
        pid = GetCurrentProcessId()
        guard let creation = Self.creationTime(of: GetCurrentProcess()) else { return nil }
        self.creation = creation
    }

    init?(argument: String) {
        guard argument.hasPrefix(Self.option) else { return nil }
        let parts = argument.dropFirst(Self.option.count).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let pid = DWORD(parts[0]), pid != 0,
              let creation = UInt64(parts[1]), creation != 0 else { return nil }
        self.pid = pid
        self.creation = creation
    }

    var argument: String { Self.option + String(pid) + "-" + String(creation) }

    static func launcher(nextTo host: URL) -> URL? {
        guard host.lastPathComponent.caseInsensitiveCompare("CraHost.exe") == .orderedSame else { return nil }
        let launcher = host.deletingLastPathComponent().appendingPathComponent("Cra.exe")
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: launcher.path, isDirectory: &directory),
              !directory.boolValue else { return nil }
        return launcher
    }

    /// Runs in the installed launcher before it opens the profile or starts a new browser host.
    func waitForHost(at host: URL) throws {
        guard let old = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE), false, pid) else {
            if GetLastError() == ERROR_INVALID_PARAMETER { return } // The old PID has already exited.
            throw Self.win32Error()
        }
        defer { CloseHandle(old) }
        guard let actualCreation = Self.creationTime(of: old) else { throw Self.win32Error() }
        guard actualCreation == creation else { return }

        var path = [WCHAR](repeating: 0, count: 32768)
        var count = DWORD(path.count)
        if WaitForSingleObject(old, 0) == WAIT_OBJECT_0 { return }
        guard QueryFullProcessImageNameW(old, 0, &path, &count) else {
            if WaitForSingleObject(old, 0) == WAIT_OBJECT_0 { return }
            throw Self.win32Error()
        }
        let active = URL(fileURLWithPath: String(decoding: path.prefix(Int(count)), as: UTF16.self))
        guard active.standardizedFileURL.path.caseInsensitiveCompare(host.standardizedFileURL.path) == .orderedSame else {
            throw CocoaError(.fileReadNoPermission)
        }
        switch WaitForSingleObject(old, 30_000) {
        case WAIT_OBJECT_0: return
        case DWORD(WAIT_TIMEOUT): throw NSError(domain: "Win32", code: Int(ERROR_TIMEOUT))
        default: throw Self.win32Error()
        }
    }

    private static func creationTime(of process: HANDLE?) -> UInt64? {
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(process, &created, &exited, &kernel, &user) else { return nil }
        return UInt64(created.dwHighDateTime) << 32 | UInt64(created.dwLowDateTime)
    }

    private static func win32Error() -> NSError {
        NSError(domain: "Win32", code: Int(GetLastError()))
    }
}
#endif
