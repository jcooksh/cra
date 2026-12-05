#if os(Windows)
import Foundation
import WinSDK

public final class NSScreen {
    public let backingScaleFactor: CGFloat

    private init(dpi: UINT) {
        backingScaleFactor = CGFloat(dpi) / 96
    }

    /// Uses the active window of the calling UI thread, with the primary desktop as the fallback.
    @MainActor
    public static var main: NSScreen? {
        if let window = GetActiveWindow() {
            let dpi = GetDpiForWindow(window)
            if dpi > 0 { return NSScreen(dpi: dpi) }
        }
        let dpi = GetDpiForSystem()
        return dpi > 0 ? NSScreen(dpi: dpi) : nil
    }
}
#endif
