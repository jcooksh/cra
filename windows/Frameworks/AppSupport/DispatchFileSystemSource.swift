#if os(Windows)
import Darwin
import Dispatch
import Foundation
import WinSDK

extension DispatchSource {
    public struct FileSystemEvent: OptionSet, RawRepresentable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let delete = FileSystemEvent(rawValue: 0x1)
        public static let write = FileSystemEvent(rawValue: 0x2)
        public static let extend = FileSystemEvent(rawValue: 0x4)
        public static let attrib = FileSystemEvent(rawValue: 0x8)
        public static let link = FileSystemEvent(rawValue: 0x10)
        public static let rename = FileSystemEvent(rawValue: 0x20)
        public static let revoke = FileSystemEvent(rawValue: 0x40)
        public static let funlock = FileSystemEvent(rawValue: 0x100)
        public static let all: FileSystemEvent = [
            .delete, .write, .extend, .attrib, .link, .rename, .revoke, .funlock
        ]
    }

    public static func makeFileSystemObjectSource(
        fileDescriptor: Int32,
        eventMask: FileSystemEvent,
        queue: DispatchQueue? = nil
    ) -> DispatchSourceFileSystemObject {
        DispatchSourceFileSystemObject(
            fileDescriptor: fileDescriptor,
            eventMask: eventMask,
            queue: queue ?? .global()
        )
    }
}

/// Watches a directory or file descriptor for filesystem changes using Windows
/// change notifications, delivering events and cancellation on the target queue.
public final class DispatchSourceFileSystemObject: @unchecked Sendable {
    private struct WaitHandles: @unchecked Sendable {
        let stop: HANDLE
        let changed: HANDLE
    }

    private let lock = NSLock()
    private let fileDescriptor: Int32
    private let eventMask: DispatchSource.FileSystemEvent
    private let queue: DispatchQueue

    private var eventHandler: (() -> Void)?
    private var cancelHandler: (() -> Void)?
    private var registrationHandler: (() -> Void)?

    private var latestData: DispatchSource.FileSystemEvent = []
    private var suspendedCount = 1
    private var started = false
    private var cancelled = false
    private var cancelDispatched = false
    private var stopEvent: HANDLE?
    private var changedEvent: HANDLE?

    public var handle: Int32 { fileDescriptor }
    public var mask: DispatchSource.FileSystemEvent { eventMask }
    public var data: DispatchSource.FileSystemEvent { lock.withLock { latestData } }
    public var isCancelled: Bool { lock.withLock { cancelled } }

    fileprivate init(
        fileDescriptor: Int32,
        eventMask: DispatchSource.FileSystemEvent,
        queue: DispatchQueue
    ) {
        self.fileDescriptor = fileDescriptor
        self.eventMask = eventMask
        self.queue = queue
        setupWatcherHandles()
    }

    public func setEventHandler(
        qos: DispatchQoS = .unspecified,
        flags: DispatchWorkItemFlags = [],
        handler: (() -> Void)?
    ) {
        lock.withLock { eventHandler = handler }
    }

    public func setCancelHandler(
        qos: DispatchQoS = .unspecified,
        flags: DispatchWorkItemFlags = [],
        handler: (() -> Void)?
    ) {
        lock.withLock { cancelHandler = handler }
    }

    public func setRegistrationHandler(
        qos: DispatchQoS = .unspecified,
        flags: DispatchWorkItemFlags = [],
        handler: (() -> Void)?
    ) {
        lock.withLock { registrationHandler = handler }
    }

    public func activate() {
        resume()
    }

    public func resume() {
        let action: (registration: (() -> Void)?, handles: WaitHandles?) = lock.withLock {
            if suspendedCount > 0 { suspendedCount -= 1 }
            guard suspendedCount == 0, !started, !cancelled else { return (nil, nil) }
            started = true
            let reg = registrationHandler
            registrationHandler = nil
            if let stop = stopEvent, let changed = changedEvent {
                return (reg, WaitHandles(stop: stop, changed: changed))
            }
            return (reg, nil)
        }

        if let registration = action.registration {
            queue.async(execute: registration)
        }

        if let wait = action.handles {
            startWaitLoop(wait)
        }
    }

    public func suspend() {
        lock.withLock { suspendedCount += 1 }
    }

    public func cancel() {
        let pendingCancel: (() -> Void)? = lock.withLock {
            guard !cancelled else { return nil }
            cancelled = true
            if let stopEvent { _ = SetEvent(stopEvent) }
            if !started {
                if let stopEvent {
                    _ = CloseHandle(stopEvent)
                    self.stopEvent = nil
                }
                if let changedEvent {
                    _ = FindCloseChangeNotification(changedEvent)
                    self.changedEvent = nil
                }
                guard !cancelDispatched else { return nil }
                cancelDispatched = true
                let handler = cancelHandler
                cancelHandler = nil
                return handler
            }
            if changedEvent == nil {
                guard !cancelDispatched else { return nil }
                cancelDispatched = true
                let handler = cancelHandler
                cancelHandler = nil
                return handler
            }
            return nil
        }

        if let pendingCancel {
            queue.async(execute: pendingCancel)
        }
    }

    deinit {
        if started {
            cancel()
        } else {
            if let stopEvent { _ = CloseHandle(stopEvent) }
            if let changedEvent { _ = FindCloseChangeNotification(changedEvent) }
        }
    }

    private func setupWatcherHandles() {
        guard fileDescriptor >= 0, let watchDirectory = Self.directoryPath(for: fileDescriptor) else { return }
        let filter = Self.notifyFilter(for: eventMask)
        let wide = Array(watchDirectory.utf16) + [0]
        guard let changed = wide.withUnsafeBufferPointer({
            FindFirstChangeNotificationW($0.baseAddress, false, filter)
        }), changed != INVALID_HANDLE_VALUE else { return }
        guard let stop = CreateEventW(nil, true, false, nil) else {
            _ = FindCloseChangeNotification(changed)
            return
        }
        changedEvent = changed
        stopEvent = stop
    }

    private func startWaitLoop(_ wait: WaitHandles) {
        let targetQueue = queue
        let mask = eventMask
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer {
                var cancelToRun: (() -> Void)?
                if let self {
                    cancelToRun = self.lock.withLock {
                        self.cancelled = true
                        self.stopEvent = nil
                        self.changedEvent = nil
                        guard !self.cancelDispatched else { return nil }
                        self.cancelDispatched = true
                        let handler = self.cancelHandler
                        self.cancelHandler = nil
                        return handler
                    }
                }
                _ = CloseHandle(wait.stop)
                _ = FindCloseChangeNotification(wait.changed)
                if let cancelToRun {
                    targetQueue.async(execute: cancelToRun)
                }
            }

            let handles: [HANDLE?] = [wait.stop, wait.changed]
            while handles.withUnsafeBufferPointer({
                WaitForMultipleObjects(2, $0.baseAddress, false, INFINITE)
            }) == WAIT_OBJECT_0 + 1 {
                guard let self, !self.isCancelled else { return }
                guard FindNextChangeNotification(wait.changed) else { return }
                let handler: (() -> Void)? = self.lock.withLock {
                    guard !self.cancelled, self.suspendedCount == 0 else { return nil }
                    self.latestData = mask
                    return self.eventHandler
                }
                if let handler {
                    targetQueue.async(execute: handler)
                }
            }
        }
    }

    private static func directoryPath(for fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return nil }
        let path = String(cString: buffer)
        guard !path.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            if isDirectory.boolValue { return path }
            return URL(fileURLWithPath: path).deletingLastPathComponent().path
        }
        return path
    }

    private static func notifyFilter(for mask: DispatchSource.FileSystemEvent) -> DWORD {
        var filter: UInt32 = 0
        if mask.contains(.write) || mask.contains(.extend) {
            filter |= UInt32(FILE_NOTIFY_CHANGE_LAST_WRITE | FILE_NOTIFY_CHANGE_SIZE)
        }
        if mask.contains(.rename) || mask.contains(.delete) || mask.contains(.link) {
            filter |= UInt32(FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME)
        }
        if mask.contains(.attrib) {
            filter |= UInt32(FILE_NOTIFY_CHANGE_ATTRIBUTES)
        }
        if filter == 0 {
            filter = UInt32(FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_LAST_WRITE)
        }
        return DWORD(filter)
    }
}
#endif
