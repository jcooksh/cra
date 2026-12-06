#if os(Windows)
import WinSDK

public enum NSSound {
    public static func beep() {
        _ = MessageBeep(UINT(MB_OK))
    }
}
#endif
