#if os(Windows)
import Foundation
import WinHost
import WinSDK

public extension NSWindow {
    @MainActor var screen: NSScreen? {
        if let handle = placementHandle { return NSScreen.screen(for: handle) }
        if let savedPlacementScreen, let connected = NSScreen.screens.first(where: { $0 == savedPlacementScreen }) {
            return connected
        }
        return frame.isEmpty ? nil : NSScreen.screen(forFrame: frame)
    }

    @MainActor var mouseLocationOutsideOfEventStream: NSPoint {
        var point = POINT()
        guard GetCursorPos(&point) else { return .zero }
        if let hwnd = placementHandle {
            var client = RECT()
            let dpi = GetDpiForWindow(hwnd)
            if dpi > 0, GetClientRect(hwnd, &client), ScreenToClient(hwnd, &point) {
                let scale = CGFloat(dpi) / 96
                return NSPoint(x: CGFloat(point.x) / scale, y: (CGFloat(client.bottom) - CGFloat(point.y)) / scale)
            }
        }
        return convertPoint(fromScreen: NSEvent.mouseLocation)
    }

    @MainActor func center() {
        guard let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let x = max(visible.minX, min(visible.maxX - frame.width, visible.midX - frame.width / 2))
        let y = min(visible.maxY - frame.height, max(visible.minY, visible.midY - frame.height / 2))
        setFrame(NSRect(x: x.rounded(), y: y.rounded(),
                        width: frame.width, height: frame.height), display: false, on: screen)
    }

    @MainActor func setContentSize(_ size: NSSize) {
        let inset = styleMask.contains(.fullSizeContentView) ? 0 : captionContentInset
        let height = max(size.height + inset, minimumContentSize.height)
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: size.width, height: height), display: true)
    }

    @MainActor func setFrameOrigin(_ origin: NSPoint) {
        setFrame(NSRect(origin: origin, size: frame.size), display: false)
    }

    @MainActor func setFrameTopLeftPoint(_ point: NSPoint) {
        setFrameOrigin(NSPoint(x: point.x, y: point.y - frame.height))
    }

    @MainActor func setFrame(_ frame: NSRect, display: Bool) {
        setFrame(frame, display: display, on: nil)
    }

    @MainActor func setFrame(_ frame: NSRect, display: Bool, animate: Bool) {
        setFrame(frame, display: display, on: nil)
    }

    /// Explicit display for screen selectors such as CRA_TEST_SCREEN.
    @MainActor func setFrame(_ frame: NSRect, display: Bool, on preferredScreen: NSScreen?) {
        frameAnimation = nil
        applyAnimatedFrame(frame, display: display, on: preferredScreen)
    }

    @MainActor internal func applyAnimatedFrame(_ requested: NSRect, display: Bool, on preferredScreen: NSScreen? = nil) {
        guard !fullscreenTransition, !isFullscreenForMenu,
              requested.minX.isFinite, requested.minY.isFinite, requested.width.isFinite, requested.height.isFinite,
              requested.width > 0, requested.height > 0 else { return }
        let minimum = minimumContentSize
        let frame = NSRect(origin: requested.origin, size: NSSize(width: max(requested.width, minimum.width),
                                                                   height: max(requested.height, minimum.height)))
        let connected = preferredScreen.flatMap { preferred in NSScreen.screens.first { $0 == preferred } }
        let screen = connected ?? NSScreen.screen(forFrame: frame, preferring: self.screen)
        guard let hwnd = placementHandle else {
            guard nativeWindowHandle == nil else { return }
            savedPlacementScreen = screen
            let previousFrame = self.frame
            updatePlatformGeometry(contentFrameInScreen: frame, backingScaleFactor: screen?.backingScaleFactor ?? 1)
            if self.frame == frame { notifyFrameChange(from: previousFrame) }
            return
        }
        guard let screen, applyWindowsContentFrame(frame, using: screen, to: hwnd) else { return }
        if display { platformHost?.invalidate() }
    }

    /// Read the live client frame in AppKit points on the window's actual monitor.
    func readWindowsContentFrame() -> NSRect? {
        guard let handle = placementHandle, !IsIconic(handle) else { return nil }
        let dpi = GetDpiForWindow(handle)
        var client = RECT()
        guard dpi != 0, GetClientRect(handle, &client) else { return nil }
        var origin = POINT(x: client.left, y: client.bottom)
        guard ClientToScreen(handle, &origin) else { return nil }
        let scale = CGFloat(dpi) / 96
        guard let screen = MainActor.assumeIsolated({ NSScreen.screen(for: handle) }) else { return nil }
        return NSRect(origin: screen.logicalPoint(fromNative: origin, scale: scale),
                      size: NSSize(width: (CGFloat(client.right) - CGFloat(client.left)) / scale,
                                   height: (CGFloat(client.bottom) - CGFloat(client.top)) / scale))
    }

    /// Cra's in-content title area performs the same action as the Windows
    /// caption of a resizable window.
    func performWindowsTitleBarDoubleClick() {
        guard isVisible, !styleMask.contains(.fullScreen) else { return }
        performZoom(nil)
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

    private func applyWindowsContentFrame(_ frame: NSRect, using screen: NSScreen, to hwnd: HWND) -> Bool {
        craEnsurePerMonitorDpiAwareness()
        let top = screen.nativePoint(fromLogical: NSPoint(x: frame.minX, y: frame.maxY))
        let scale = screen.backingScaleFactor
        let dpi = UINT((scale * 96).rounded())
        let style = DWORD(truncatingIfNeeded: GetWindowLongPtrW(hwnd, GWL_STYLE))
        let exStyle = DWORD(truncatingIfNeeded: GetWindowLongPtrW(hwnd, GWL_EXSTYLE))
        var insets = CraRect()
        if craWindowAdjustContentInsets(UnsafeMutableRawPointer(hwnd), dpi, &insets) == 0 {
            var native = RECT()
            guard AdjustWindowRectExForDpi(&native, style, GetMenu(hwnd) != nil, exStyle, dpi) else { return false }
            insets = CraRect(x: Double(native.left), y: Double(native.top),
                             width: Double(native.right) - Double(native.left),
                             height: Double(native.bottom) - Double(native.top))
        }
        guard let x = Int32(exactly: top.x.rounded() + insets.x),
              let y = Int32(exactly: top.y.rounded() + insets.y),
              let width = Int32(exactly: (frame.width * scale).rounded() + insets.width),
              let height = Int32(exactly: (frame.height * scale).rounded() + insets.height),
              width > 0, height > 0 else { return false }
        let before = GetDpiForWindow(hwnd)
        let flags = UINT(SWP_NOACTIVATE | SWP_NOZORDER)
        guard SetWindowPos(hwnd, nil, x, y, width, height, flags) else { return false }
        // WM_DPICHANGED can set its suggested size during the first move across
        // a monitor seam. Apply the requested client size at the new DPI.
        if before != dpi, placementHandle == hwnd, GetDpiForWindow(hwnd) == dpi {
            return SetWindowPos(hwnd, nil, x, y, width, height, flags)
        }
        return true
    }

    private var placementHandle: HWND? {
        guard let handle = nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetWindowThreadProcessId(handle, nil) == GetCurrentThreadId() else { return nil }
        return handle
    }
}
#endif
