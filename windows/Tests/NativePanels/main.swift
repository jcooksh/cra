import AppKit
import Dispatch
import Foundation
import WinSDK

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class KeyProbeView: NSView {
    var keys: [UInt16] = []
    @MainActor override var needsPanelToBecomeKey: Bool { true }
    @MainActor override var acceptsFirstResponder: Bool { true }
    @MainActor override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
}

@MainActor
final class PanelChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let root = NSWindow(contentRect: .init(x: 0, y: 0, width: 760, height: 540),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let find = FindBarPanel()
    private let floating = KeyPanel(contentRect: .init(x: 160, y: 170, width: 230, height: 135),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let persistent = KeyPanel(contentRect: .init(x: 420, y: 170, width: 230, height: 135),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let probe = KeyProbeView()
    private var foreign: HWND?
    private var results: [String] = []

    private func hwnd(_ window: NSWindow) -> HWND? {
        window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
    }

    private func check(_ passed: Bool, _ name: String) {
        results.append((passed ? "PASS " : "FAIL ") + name)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        check(PlatformWindow(window: root).open(title: "Cra native panels", maximized: true),
              "create foreground host")
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { self.openFindPanel() }
    }

    private func openFindPanel() {
        let rootHandle = hwnd(root)
        check(rootHandle != nil && rootHandle == GetForegroundWindow() && IsZoomed(rootHandle) &&
              MonitorFromWindow(rootHandle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "use maximized primary interactive desktop")

        find.setFrameOrigin(NSPoint(x: 230, y: 386))
        find.contentView = probe
        root.addChildWindow(find, ordered: .above)
        find.makeKeyAndOrderFront(nil)
        guard let handle = hwnd(find) else {
            check(false, "open original find panel")
            finish()
            return
        }
        check(find.isVisible && app.keyWindow === find && app.mainWindow === root &&
              GetWindow(handle, UINT(GW_OWNER)) == rootHandle &&
              (GetWindowLongPtrW(handle, GWL_STYLE) & LONG_PTR(WS_CAPTION)) == 0,
              "original FindBarPanel is borderless, owned, and key without becoming main")
        check(find.makeFirstResponder(probe), "original panel accepts its keyboard responder")
        _ = PostMessageW(handle, UINT(WM_KEYDOWN), WPARAM(0x41), 1 | (0x1E << 16))
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { self.openUtilityPanels() }
    }

    private func openUtilityPanels() {
        check(probe.keys == [0], "real Windows key delivered to the find panel responder")
        root.makeKey()
        floating.becomesKeyOnlyIfNeeded = true
        floating.isFloatingPanel = true
        floating.contentView = NSView()
        persistent.hidesOnDeactivate = false
        root.addChildWindow(floating, ordered: .above)
        root.addChildWindow(persistent, ordered: .above)
        guard let floatingHandle = hwnd(floating), let persistentHandle = hwnd(persistent) else {
            check(false, "open utility panels")
            finish()
            return
        }
        let required = LONG_PTR(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST)
        check((GetWindowLongPtrW(floatingHandle, GWL_EXSTYLE) & required) == required &&
              app.keyWindow === root && floating.isVisible && persistent.isVisible,
              "floating nonactivating panel uses native topmost and tool-window styles")
        floating.isFloatingPanel = false
        check((GetWindowLongPtrW(floatingHandle, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOPMOST)) == 0,
              "clearing floating removes the native topmost style")
        floating.isFloatingPanel = true

        var restore = POINT(), target = POINT(x: 25, y: 20)
        _ = GetCursorPos(&restore)
        _ = ClientToScreen(floatingHandle, &target)
        _ = SetCursorPos(target.x, target.y)
        let withoutText = SendMessageW(floatingHandle, UINT(WM_MOUSEACTIVATE), 0, 0)
        floating.contentView = KeyProbeView()
        let withText = SendMessageW(floatingHandle, UINT(WM_MOUSEACTIVATE), 0, 0)
        _ = SetCursorPos(restore.x, restore.y)
        check(withoutText == LRESULT(MA_NOACTIVATE) && withText == LRESULT(MA_ACTIVATE) &&
              app.keyWindow === floating,
              "native mouse activation focuses the key-seeking view's panel")
        root.makeKey()

        let name = Array("STATIC".utf16) + [0]
        foreign = name.withUnsafeBufferPointer {
            CreateWindowExW(0, $0.baseAddress, $0.baseAddress, DWORD(WS_OVERLAPPEDWINDOW),
                            25, 25, 220, 140, nil, nil, GetModuleHandleW(nil), nil)
        }
        guard let foreign else {
            check(false, "create unmanaged focus target")
            finish()
            return
        }
        _ = ShowWindow(foreign, SW_SHOWNORMAL)
        _ = SetForegroundWindow(foreign)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) {
            self.check(GetForegroundWindow() == foreign && !self.app.isActive && !self.floating.isVisible &&
                       self.floating.parent === self.root && self.persistent.isVisible && self.find.isVisible,
                       "deactivation hides the configured panel and preserves ownership")
            self.persistent.makeKeyAndOrderFront(nil)
            self.check(GetForegroundWindow() == foreign && IsWindowVisible(persistentHandle),
                       "nonactivating panel does not steal foreground from an unmanaged window")
            self.root.makeKey()
            _ = DestroyWindow(foreign)
            self.foreign = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) {
                self.check(self.app.keyWindow === self.root && self.floating.isVisible,
                           "reactivation restores the previously ordered panel")
                self.finish()
            }
        }
    }

    private func finish() {
        if let foreign { _ = DestroyWindow(foreign) }
        let success = results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = PanelChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
