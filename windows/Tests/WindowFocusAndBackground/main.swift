import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class WindowFocusChecks: NSApplicationDelegate, NSTextFieldDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 680, height: 500),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let content = NSView(frame: .zero)
    private let first = NSTextField(frame: NSRect(x: 80, y: 120, width: 180, height: 25))
    private let second = NSTextField(frame: NSRect(x: 80, y: 160, width: 180, height: 25))
    private let disabled = NSButton(frame: NSRect(x: 80, y: 200, width: 180, height: 25))
    private let added = NSButton(frame: NSRect(x: 80, y: 240, width: 180, height: 25))
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 140, height: 100),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var results: [String] = []
    private var interceptTab = true
    private var commands: [Selector] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        first.isEditable = true
        second.isEditable = true
        first.stringValue = "First"
        second.stringValue = "Second"
        first.delegate = self
        second.delegate = self
        disabled.title = "Unavailable"
        disabled.isEnabled = false
        added.title = "Current toolbar action"
        content.addSubview(first)
        content.addSubview(second)
        content.addSubview(disabled)
        MainWindowPresentation.install(content, background: NSColor(red: 0.08, green: 0.72, blue: 0.17, alpha: 1), in: window)
        check(PlatformWindow(window: window).open(title: "Original Cra window focus and background", maximized: true),
              "open main-window focus and painting configuration")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.exercise() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        commands.append(selector)
        return interceptTab && control === first
    }

    private func exercise() {
        guard let handle = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == handle, IsZoomed(handle), MonitorFromWindow(handle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "foreground on maximized primary")
            finish()
            return
        }
        let background = pixel(in: handle, x: 320, y: 120)
        check(green(background), "original NSWindow background reaches actual client pixels")
        check(window.makeFirstResponder(first) && first.currentEditor() != nil, "focus the first native EDIT")
        sendTab()
        check(first.currentEditor() != nil && commands.last == Selector("insertTab:"), "field delegate receives Tab before traversal")
        interceptTab = false
        sendTab()
        check(second.currentEditor() != nil && first.currentEditor() == nil, "unhandled native EDIT Tab goes to the next visible field")
        content.addSubview(added)
        sendTab()
        check(window.firstResponder === added && GetFocus() == handle, "new toolbar control joins the loop and the disabled control is skipped")
        sendTab(backward: true)
        check(second.currentEditor() != nil, "Shift+Tab goes backward from a Swift control to the native EDIT")
        sendTab(backward: true)
        check(first.currentEditor() != nil && commands.last == Selector("insertBacktab:"), "reverse native traversal preserves the original field-editor selector")
        added.isHidden = true
        sendTab(backward: true)
        check(second.currentEditor() != nil, "reverse traversal wraps and skips hidden controls")

        panel.setFrame(NSRect(x: window.frame.minX + 350, y: window.frame.minY + 200, width: 140, height: 100), display: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let swatch = NSView(frame: NSRect(x: 8, y: 8, width: 32, height: 32))
        swatch.wantsLayer = true
        swatch.layer?.backgroundColor = NSColor(red: 0.1, green: 0.2, blue: 0.85, alpha: 1).cgColor
        panel.contentView?.addSubview(swatch)
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(230)) {
            guard let hwnd = self.panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { self.finish(); return }
            let scale = self.panel.backingScaleFactor
            let gap = self.pixel(in: hwnd, x: Int32(105 * scale), y: Int32(50 * scale), presented: true)
            let painted = self.pixel(in: hwnd, x: Int32(20 * scale), y: Int32(76 * scale), presented: true)
            self.check(self.green(gap) && (painted >> 16) & 255 > 175,
                       "a nonopaque HWND shows the owner through its clear background while still drawing its content (\(gap), \(painted))")
            self.panel.isOpaque = true
            self.panel.backgroundColor = NSColor(red: 0.8, green: 0.14, blue: 0.08, alpha: 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(230)) {
                let opaque = self.pixel(in: hwnd, x: Int32(105 * scale), y: Int32(50 * scale), presented: true)
                self.check(opaque & 255 > 170 && ((opaque >> 8) & 255) < 70,
                           "switching to opaque restores a solid client background")
                self.finish()
            }
        }
    }

    private func sendTab(backward: Bool = false) {
        guard let target = GetFocus() else { return }
        var saved = [UInt8](repeating: 0, count: 256)
        _ = GetKeyboardState(&saved)
        var state = saved
        state[Int(VK_SHIFT)] = backward ? 0x80 : 0
        _ = SetKeyboardState(&state)
        _ = SendMessageW(target, UINT(WM_KEYDOWN), WPARAM(VK_TAB), 1)
        _ = SetKeyboardState(&saved)
    }

    private func pixel(in hwnd: HWND, x: Int32, y: Int32, presented: Bool = false) -> COLORREF {
        _ = UpdateWindow(hwnd)
        var point = POINT(x: x, y: y)
        if presented, !ClientToScreen(hwnd, &point) { return COLORREF.max }
        let surface = presented ? nil : hwnd
        guard let dc = GetDC(surface) else { return COLORREF.max }
        defer { _ = ReleaseDC(surface, dc) }
        return GetPixel(dc, point.x, point.y)
    }

    private func green(_ color: COLORREF) -> Bool { ((color >> 8) & 255) > 150 && (color & 255) < 80 }
    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }
    private func finish() {
        let success = results.count == 11 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = WindowFocusChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
