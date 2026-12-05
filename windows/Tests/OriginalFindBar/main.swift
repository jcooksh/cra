import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class FindBarChecks: NSApplicationDelegate {
    private let owner = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                 styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let panel = FindBarPanel()
    private let overlay = OverlayState()
    private var changes: [String] = []
    private var requests: [(String, Bool)] = []
    private var closed = false
    private var results: [String] = []

    private lazy var bar = FindBarView(overlay: overlay, onFind: { [weak self] query, forward in
        self?.requests.append((query, forward))
    }, onClose: { [weak self] in
        guard let self else { return }
        self.closed = true
        self.overlay.findVisible = false
        self.owner.removeChildWindow(self.panel)
        self.panel.orderOut(nil)
        self.owner.makeKey()
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = PlatformWindow(window: owner)
        check(host.open(title: "Cra original Find bar — native proof", maximized: true), "open maximized original bar owner")
        overlay.onFindQueryChange = { [weak self] in self?.changes.append($0) }
        overlay.findVisible = true
        overlay.findFocusToken += 1

        guard let content = panel.contentView else {
            check(false, "the original Find bar panel has its content view before presentation")
            finish()
            return
        }
        bar.frame = content.bounds
        bar.autoresizingMask = [.width, .height]
        content.addSubview(bar)
        owner.addChildWindow(panel, ordered: .above)
        panel.setFrameOrigin(NSPoint(x: owner.frame.maxX - panel.frame.width - 30, y: owner.frame.maxY - 90))
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(900)) { self.exercise() }
    }

    private func check(_ passed: Bool, _ text: String) {
        results.append((passed ? "PASS " : "FAIL ") + text)
    }

    private func exercise() {
        guard let hwnd = panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              let ownerHWND = owner.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              let editor = GetFocus(), let fieldEditor = panel.firstResponder as? NSTextView,
              let field = fieldEditor.delegate as? NSTextField else {
            check(false, "the original Find panel establishes the real field editor and HWND focus")
            finish()
            return
        }
        check(GetForegroundWindow() == hwnd && GetParent(editor) == hwnd && IsZoomed(ownerHWND) &&
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) &&
              panel.parent === owner && field.currentEditor() === fieldEditor && field.placeholderString == "Find in page",
              "focus a Unicode Win32 edit child in the original Find panel on the primary desktop")

        for char in "café".utf16 { _ = SendMessageW(editor, UINT(WM_CHAR), WPARAM(char), 1) }
        check(overlay.findQuery == "café" && changes.last == "café", "native Unicode typing synchronously updates original Find state")
        fieldEditor.selectedRange = NSRange(location: 0, length: 4)
        check(fieldEditor.selectedRange == NSRange(location: 0, length: 4), "field editor uses native UTF-16 selection")
        _ = SendMessageW(editor, UINT(WM_CHAR), WPARAM(0x78), 1)
        check(overlay.findQuery == "x", "native typing replaces the selected range")
        let count = changes.count
        _ = SendMessageW(editor, UINT(WM_IME_STARTCOMPOSITION), 0, 0)
        _ = SendMessageW(editor, UINT(WM_IME_CHAR), WPARAM(0x6771), 1)
        check(changes.count == count && overlay.findQuery == "x", "IME composition does not start an intermediate page search")
        _ = SendMessageW(editor, UINT(WM_IME_ENDCOMPOSITION), 0, 0)
        // The Unicode EDIT queues WM_CHAR from WM_IME_CHAR. Let its native
        // message pump deliver that character before sending the next action.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75)) {
            self.checkInputCommands(editor: editor, owner: ownerHWND, count: count)
        }
    }

    private func checkInputCommands(editor: HWND, owner: HWND, count: Int) {
        check(overlay.findQuery == "x東" && changes.count == count + 1, "Unicode IME message commits the native text once")
        _ = SendMessageW(editor, UINT(WM_KEYDOWN), WPARAM(VK_RETURN), 1 | (0x1C << 16))
        check(requests.last?.0 == "x東" && requests.last?.1 == true, "native Return searches forward with the current query")
        var keyState = [UInt8](repeating: 0, count: 256)
        if GetKeyboardState(&keyState) {
            var shifted = keyState
            shifted[Int(VK_SHIFT)] |= 0x80
            _ = SetKeyboardState(&shifted)
            _ = SendMessageW(editor, UINT(WM_KEYDOWN), WPARAM(VK_RETURN), 1 | (0x1C << 16))
            _ = SetKeyboardState(&keyState)
        }
        check(requests.last?.1 == false, "native Shift-Return uses original backward Find action")
        overlay.findMatchCount = 7
        overlay.findActiveMatch = 2
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75)) {
            self.checkResult(editor: editor, owner: owner)
        }
    }

    private func checkResult(editor: HWND, owner: HWND) {
        let count = bar.subviews.compactMap { $0 as? NSTextField }.first { !$0.isEditable }
        check(count?.stringValue == "2/7" && count?.isHidden == false, "original panel renders live match count")
        let glyphs = bar.subviews.compactMap { ($0 as? NSButton)?.image?.systemSymbolName }
        check(glyphs == ["chevron.up", "chevron.down", "xmark"], "original panel lays out all three glyph buttons")
        if let back = bar.subviews.compactMap({ $0 as? NSButton }).first { back.performClick(nil) }
        check(requests.count == 3 && requests.last?.0 == "x東" && requests.last?.1 == false,
              "original Previous button uses the same current query as keyboard")
        _ = SendMessageW(editor, UINT(WM_KEYDOWN), WPARAM(VK_ESCAPE), 1 | (1 << 16))
        check(closed && !overlay.findVisible && panel.parent == nil && GetForegroundWindow() == owner,
              "native Escape calls original Close, hides the panel, and restores its owner's foreground")
        finish()
    }

    private func finish() {
        let success = results.allSatisfy { $0.hasPrefix("PASS ") } && results.count > 5
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = FindBarChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
