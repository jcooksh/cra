#if os(Windows)
import Synchronization
import WinSDK

public enum CGEventSourceStateID: Int32, Sendable {
    case privateState = -1
    case combinedSessionState = 0
    case hidSystemState = 1
}

public final class CGEventSource: @unchecked Sendable {
    public let stateID: CGEventSourceStateID
    private static let primaryButtonDown = Mutex<UInt32?>(nil)

    public init?(stateID: CGEventSourceStateID) {
        self.stateID = stateID
    }

    /// Called while dispatching the AppKit host's actual Win32 button message.
    public static func recordPrimaryButtonDown() {
        let tick = UInt32(bitPattern: GetMessageTime())
        primaryButtonDown.withLock { $0 = tick }
    }

    public static func secondsSinceLastEventType(_ state: CGEventSourceStateID, eventType: CGEventType) -> Double {
        let last: UInt32
        if eventType == .leftMouseDown {
            guard let tick = primaryButtonDown.withLock({ $0 }) else { return .infinity }
            last = tick
        } else if eventType == .any {
            var info = LASTINPUTINFO(cbSize: UINT(MemoryLayout<LASTINPUTINFO>.size), dwTime: 0)
            guard GetLastInputInfo(&info) else { return 0 }
            last = info.dwTime
        } else {
            var info = LASTINPUTINFO(cbSize: UINT(MemoryLayout<LASTINPUTINFO>.size), dwTime: 0)
            guard GetLastInputInfo(&info) else { return 0 }
            last = info.dwTime
        }
        // Win32 input timestamps share the wrapping 32-bit uptime clock.
        return Double(GetTickCount() &- last) / 1_000
    }
}
#endif
