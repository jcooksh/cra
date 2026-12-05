import AppKit
import Dispatch
import Foundation
import WinHost
import WinSDK

@MainActor
final class WindowShadowChecks: NSApplicationDelegate {
    private let host = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 680, height: 500),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let panel = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 180, height: 110),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        host.backgroundColor = .white
        panel.backgroundColor = NSColor(red: 0.3, green: 0.5, blue: 0.8, alpha: 1)
        check(PlatformWindow(window: host).open(title: "Cra native window shadow and input haptics", maximized: true),
              "open the standard titled host")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.exercise() }
    }

    private func exercise() {
        guard let hwnd = host.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "foreground on maximized primary")
            finish()
            return
        }
        let status = craInputHapticsStatus()
        let performer = NSHapticFeedbackManager.defaultPerformer
        check((-1...1).contains(status) && performer.isAvailable == (status == 1),
              "platform haptic availability is measured through InputHapticsManager (\(status))")
        let sent = craPerformInputHaptic(CraHapticAlignment)
        performer.perform(.alignment, performanceTime: .now)
        performer.perform(.generic, performanceTime: .drawCompleted)
        check(status == 1 || sent == 0,
              "the focus-routed input haptic returns the Windows dispatch result (\(sent))")

        _ = ShowWindow(hwnd, SW_RESTORE)
        let initial = nativeFrameRendered(hwnd)
        check(host.hasShadow && initial == true, "the titled HWND starts with its native shadow policy (\(String(describing: initial)))")
        host.hasShadow = false
        let disabled = nativeFrameRendered(hwnd)
        check(!host.hasShadow && disabled == false, "DWM disables nonclient shadow rendering when requested (\(String(describing: disabled)))")
        host.hasShadow = true
        let restored = nativeFrameRendered(hwnd)
        check(host.hasShadow && restored == true, "reenabling follows the standard native frame policy (\(String(describing: restored)))")
        host.hasShadow = false
        host.isOpaque = false
        host.backgroundColor = .clear
        _ = UpdateWindow(hwnd)
        check(nativeFrameRendered(hwnd) == true, "a transparent client retains the DWM frame it requires")
        host.hasShadow = true
        host.isOpaque = true
        host.backgroundColor = .white

        panel.setFrame(NSRect(x: host.frame.minX + 350, y: host.frame.minY + 200, width: 180, height: 110), display: false)
        panel.hasShadow = true
        host.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(230)) {
            guard let panelHWND = self.panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { self.finish(); return }
            let shadowed = self.nearPanel(panelHWND)
            self.check(self.panel.hasShadow && (shadowed & 255) < 238 && GetForegroundWindow() == hwnd,
                       "the borderless panel draws a layered shadow behind itself without taking focus (\(shadowed))")
            self.panel.hasShadow = false
            self.panel.invalidateShadow()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(230)) {
                let cleared = self.nearPanel(panelHWND)
                self.check(cleared == 0x00ffffff, "disabling the panel shadow removes its actual composited pixels (\(cleared))")
                self.finish()
            }
        }
    }

    private func nativeFrameRendered(_ hwnd: HWND) -> Bool? {
        guard let module = "dwmapi.dll".withCString(encodedAs: UTF16.self, {
            LoadLibraryExW($0, nil, DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32))
        }) else { return nil }
        defer { _ = FreeLibrary(module) }
        guard let symbol = GetProcAddress(module, "DwmGetWindowAttribute") else { return nil }
        typealias Query = @convention(c) (HWND, DWORD, UnsafeMutableRawPointer, DWORD) -> HRESULT
        let query = unsafeBitCast(symbol, to: Query.self)
        var rendered: Int32 = 0
        guard query(hwnd, 1, &rendered, DWORD(MemoryLayout<Int32>.size)) >= 0 else { return nil }
        return rendered != 0
    }

    private func nearPanel(_ hwnd: HWND) -> COLORREF {
        var point = POINT(x: -3, y: Int32(55 * panel.backingScaleFactor))
        guard ClientToScreen(hwnd, &point), let dc = GetDC(nil) else { return COLORREF.max }
        defer { _ = ReleaseDC(nil, dc) }
        return GetPixel(dc, point.x, point.y)
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 9 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = WindowShadowChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
