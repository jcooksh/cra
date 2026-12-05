#if os(Windows)
import Foundation
import WinSDK

public extension NSWindow {
    /// Read the live client frame in the logical, bottom-left screen space
    /// used by the compatibility window's native move and DPI notifications.
    func readWindowsContentFrame() -> NSRect? {
        guard let handle = placementHandle else { return nil }
        let dpi = GetDpiForWindow(handle)
        var client = RECT()
        guard dpi != 0, GetClientRect(handle, &client) else { return nil }
        var origin = POINT(x: client.left, y: client.bottom)
        guard ClientToScreen(handle, &origin) else { return nil }
        let scale = CGFloat(dpi) / 96
        return NSRect(x: CGFloat(origin.x) / scale,
                      y: (CGFloat(GetSystemMetrics(SM_CYSCREEN)) - CGFloat(origin.y)) / scale,
                      width: (CGFloat(client.right) - CGFloat(client.left)) / scale,
                      height: (CGFloat(client.bottom) - CGFloat(client.top)) / scale)
    }

    /// Cra's in-content title area performs the same action as the Windows
    /// caption of a resizable window.
    func performWindowsTitleBarDoubleClick() {
        guard let handle = placementHandle, isVisible, styleMask.contains(.resizable),
              !styleMask.contains(.fullScreen) else { return }
        _ = ShowWindow(handle, IsZoomed(handle) ? SW_RESTORE : SW_MAXIMIZE)
    }

    /// Hand a live left-button drag to the system's caption move loop.
    func performDrag(with event: NSEvent) {
        guard isMovable, isVisible, !styleMask.contains(.fullScreen),
              event.type == .leftMouseDown || event.type == .leftMouseDragged,
              GetKeyState(VK_LBUTTON) < 0, let handle = placementHandle,
              GetForegroundWindow() == handle else { return }
        var pointer = POINT()
        guard GetCursorPos(&pointer) else { return }
        let packed = UInt32(UInt16(truncatingIfNeeded: pointer.x))
                   | UInt32(UInt16(truncatingIfNeeded: pointer.y)) << 16
        _ = ReleaseCapture()
        _ = SendMessageW(handle, UINT(WM_NCLBUTTONDOWN), WPARAM(HTCAPTION),
                         LPARAM(Int32(bitPattern: packed)))
    }

    private var placementHandle: HWND? {
        guard let handle = nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetWindowThreadProcessId(handle, nil) == GetCurrentThreadId() else { return nil }
        return handle
    }
}
#endif
