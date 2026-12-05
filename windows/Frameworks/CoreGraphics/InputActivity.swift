#if os(Windows)
import Synchronization
import WinSDK

public enum CGEventSourceStateID: Int32 {
    case combinedSessionState = 0
}

public enum CGEventType: UInt32 {
    case leftMouseDown = 1
    case any = 0xFFFF_FFFF
}

public enum CGEventSource {
    private static let primaryButtonDown = Mutex<UInt32?>(nil)

    /// Called while dispatching the AppKit host's actual Win32 button message.
    public static func recordPrimaryButtonDown() {
        let tick = UInt32(bitPattern: GetMessageTime())
        primaryButtonDown.withLock { $0 = tick }
    }

    public static func secondsSinceLastEventType(_ state: CGEventSourceStateID, eventType: CGEventType) -> Double {
        let last: UInt32
        switch eventType {
        case .leftMouseDown:
            guard let tick = primaryButtonDown.withLock({ $0 }) else { return .infinity }
            last = tick
        case .any:
            var info = LASTINPUTINFO(cbSize: UINT(MemoryLayout<LASTINPUTINFO>.size), dwTime: 0)
            guard GetLastInputInfo(&info) else { return 0 }
            last = info.dwTime
        }
        // Win32 input timestamps share the wrapping 32-bit uptime clock.
        return Double(GetTickCount() &- last) / 1_000
    }
}
#endif
