import Dispatch
import Foundation

#if os(Windows)
import WinSDK

/// A cancellable directory change notification. The waiter alone closes the
/// two handles after cancellation or error.
final class SearchEngineFileWatcher: @unchecked Sendable {
    // Windows event HANDLEs refer to kernel objects and can be waited on
    // or signaled from another thread.
    private struct WaitHandles: @unchecked Sendable {
        let stop: HANDLE
        let changed: HANDLE
    }

    private let lock = NSLock()
    private var stopEvent: HANDLE?
    private let changedEvent: HANDLE
    private var cancelled = false
    private var started = false
    private let file: URL

    init?(file: URL) {
        let name = Array(file.deletingLastPathComponent().path.utf16) + [0]
        guard let changed = name.withUnsafeBufferPointer({
            FindFirstChangeNotificationW($0.baseAddress, false, DWORD(FILE_NOTIFY_CHANGE_FILE_NAME |
                                                                       FILE_NOTIFY_CHANGE_LAST_WRITE |
                                                                       FILE_NOTIFY_CHANGE_SIZE))
        }), changed != INVALID_HANDLE_VALUE else { return nil }
        guard let stop = CreateEventW(nil, true, false, nil) else {
            _ = FindCloseChangeNotification(changed)
            return nil
        }
        self.file = file
        changedEvent = changed
        stopEvent = stop
    }

    var isCancelled: Bool { lock.withLock { cancelled } }

    func start(onChange: @escaping @Sendable () -> Bool) {
        guard let stop = lock.withLock({ () -> HANDLE? in
            guard !started, !cancelled else { return nil }
            started = true
            return stopEvent
        }) else { return }
        // Capture the wait handles separately. The public observer can be
        // released while its background waiter owns the resources.
        let wait = WaitHandles(stop: stop, changed: changedEvent)
        let file = self.file
        let modified = Self.modificationDate(file)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                if let self {
                    self.lock.withLock {
                        self.cancelled = true
                        self.stopEvent = nil
                        _ = CloseHandle(wait.stop)
                    }
                } else {
                    _ = CloseHandle(wait.stop)
                }
                _ = FindCloseChangeNotification(wait.changed)
            }
            var lastModified = modified
            let handles: [HANDLE?] = [wait.stop, wait.changed]
            while handles.withUnsafeBufferPointer({ WaitForMultipleObjects(2, $0.baseAddress, false, INFINITE) }) ==
                WAIT_OBJECT_0 + 1 {
                guard FindNextChangeNotification(wait.changed), self?.isCancelled == false else { return }
                if let next = Self.modificationDate(file), next != lastModified, onChange() {
                    lastModified = next
                }
            }
        }
    }

    private static func modificationDate(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if let stopEvent { _ = SetEvent(stopEvent) }
        }
    }

    deinit {
        if started {
            cancel()
        } else {
            if let stopEvent { _ = CloseHandle(stopEvent) }
            _ = FindCloseChangeNotification(changedEvent)
        }
    }
}
#else
typealias SearchEngineFileWatcher = DispatchSourceFileSystemObject
#endif
