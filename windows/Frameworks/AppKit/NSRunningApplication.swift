#if os(Windows)
import Foundation
import WinSDK

public final class NSRunningApplication: @unchecked Sendable {
    public struct ActivationOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }

    public static let current = NSRunningApplication(processIdentifier: Int32(bitPattern: GetCurrentProcessId()))!

    public static func runningApplications(withBundleIdentifier bundleIdentifier: String) -> [NSRunningApplication] {
        []
    }

    public let processIdentifier: Int32
    private let process: HANDLE
    private let preferredWindow: HWND?
    private let creationTime: UInt64

    public convenience init?(processIdentifier: Int32) {
        self.init(processIdentifier: processIdentifier, window: nil)
    }

    init?(processIdentifier: Int32, window: HWND?) {
        guard processIdentifier != 0,
              let process = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE), false,
                                        DWORD(bitPattern: processIdentifier)) else { return nil }
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(process, &created, &exited, &kernel, &user),
              WaitForSingleObject(process, 0) == WAIT_TIMEOUT,
              window == nil || Self.owner(of: window) == processIdentifier else {
            CloseHandle(process)
            return nil
        }
        self.processIdentifier = processIdentifier
        self.process = process
        preferredWindow = window
        creationTime = UInt64(created.dwHighDateTime) << 32 | UInt64(created.dwLowDateTime)
    }

    deinit { CloseHandle(process) }

    public var isTerminated: Bool { WaitForSingleObject(process, 0) != WAIT_TIMEOUT }

    public var launchDate: Date? {
        Date(timeIntervalSince1970: Double(creationTime) / 10_000_000 - 11_644_473_600)
    }

    public var executableURL: URL? {
        var path = [WCHAR](repeating: 0, count: 32768)
        var length = DWORD(path.count)
        guard QueryFullProcessImageNameW(process, 0, &path, &length) else { return nil }
        return URL(fileURLWithPath: String(decoding: path.prefix(Int(length)), as: UTF16.self))
    }

    private static func owner(of window: HWND?) -> Int32? {
        guard let window else { return nil }
        var owner: DWORD = 0
        guard GetWindowThreadProcessId(window, &owner) != 0 else { return nil }
        return Int32(bitPattern: owner)
    }

    static func owning(_ window: HWND?) -> NSRunningApplication? {
        guard let window, let pid = owner(of: window) else { return nil }
        return NSRunningApplication(processIdentifier: pid, window: window)
    }

    func isSameProcess(as other: NSRunningApplication) -> Bool {
        processIdentifier == other.processIdentifier && creationTime == other.creationTime
    }

    public var isActive: Bool {
        !isTerminated && Self.owner(of: GetForegroundWindow()) == processIdentifier
    }

    /// Windows restricts foreground transfers to processes with foreground permission.
    @MainActor @discardableResult
    public func activate(options: ActivationOptions = []) -> Bool {
        guard options.isEmpty else { return false }
        if isActive { return true }
        guard !isTerminated, let window = activationWindow(), !isTerminated,
              Self.owner(of: window) == processIdentifier else { return false }
        if IsIconic(window) { _ = ShowWindowAsync(window, SW_RESTORE) }
        return SetForegroundWindow(window) || isActive
    }

    @MainActor @discardableResult
    public func activate(from source: NSRunningApplication, options: ActivationOptions = []) -> Bool {
        guard options.isEmpty else { return false }
        if isActive { return true }
        guard source.isSameProcess(as: Self.current), source.isActive else { return false }
        return activate(options: options)
    }

    private func activationWindow() -> HWND? {
        if let preferredWindow, Self.owner(of: preferredWindow) == processIdentifier, IsWindowVisible(preferredWindow) {
            return preferredWindow
        }
        var choice = WindowChoice(pid: processIdentifier)
        withUnsafeMutablePointer(to: &choice) { storage in
            _ = EnumWindows({ window, parameter in
                guard let window, let storage = UnsafeMutablePointer<WindowChoice>(bitPattern: Int(truncatingIfNeeded: parameter)) else { return true }
                guard NSRunningApplication.owner(of: window) == storage.pointee.pid, IsWindowVisible(window),
                      GetWindow(window, UINT(GW_OWNER)) == nil,
                      GetWindowLongPtrW(window, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE) == 0 else { return true }
                storage.pointee.window = window
                return false
            }, LPARAM(Int(bitPattern: storage)))
        }
        return choice.window
    }

    private struct WindowChoice {
        let pid: Int32
        var window: HWND?
    }
}

public extension NSApplication {
    func yieldActivation(to application: NSRunningApplication) {
        guard NSRunningApplication.current.isActive, !application.isTerminated else { return }
        _ = AllowSetForegroundWindow(DWORD(bitPattern: application.processIdentifier))
    }
}
#endif
