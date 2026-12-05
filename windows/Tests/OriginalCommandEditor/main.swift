import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
private final class CommandModelReceipt: CommandTextEditingModel {
    let placeholder = "Search or Enter URL…"
    var query = ""
    var fieldText = ""
    var fieldTextVersion = 1
    var fieldTextSelected = true
    var previewText: String?
    var previewVersion = 0
    var allowCompletion = false
    var inlineCompletion: String? { query == "exa" && allowCompletion ? "example.invalid" : nil }
    var completionTargetsOpenTab = false
    var isScoped = false
    var movements: [Int] = []
    var commands: [String] = []
    var didUpdate: (() -> Void)?

    func update(query: String, allowCompletion: Bool) {
        self.query = query
        self.allowCompletion = allowCompletion
        DispatchQueue.main.async { self.didUpdate?() }
    }
    func enterScope() -> Bool { false }
    func enterScopeBySpace(before: String, after: String, typed: Bool) -> Bool { false }
    func leaveScope() { isScoped = false }
    func cancelScope() { isScoped = false }
    func moveSelection(by delta: Int) { movements.append(delta) }
    func commit() { commands.append("open " + query) }
    func commitInstantLinks() { commands.append("instant " + query) }
    func commitInBackground() { commands.append("background " + query) }
    func commitInSplit() { commands.append("split " + query) }
    func close() { commands.append("close") }
}

@MainActor
final class CommandChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let model = CommandModelReceipt()
    private lazy var command = CommandTextField(controller: model)
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let content = window.contentView else { finish(); return }
        let field = command.field
        field.frame = NSRect(x: 20, y: 20, width: 300, height: 23)
        content.addSubview(field)
        content.needsLayout = true
        model.didUpdate = { [weak self] in self?.command.update() }
        check(PlatformWindow(window: window).open(title: "Original Cra Command field", maximized: true),
              "open original Command field on the native desktop")
        command.update()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(850)) { self.checkCompletion() }
    }

    private func checkCompletion() {
        guard let host = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == host, IsZoomed(host), let editor = GetFocus(),
              GetParent(editor) == host, let text = command.field.currentEditor() else {
            check(false, "focus the original command's native field editor")
            finish()
            return
        }
        check(usesCueColor(editor) && command.field.placeholderAttributedString?.string == model.placeholder &&
              readFont(editor)?.lfWeight == FW_MEDIUM,
              "paint the original attributed placeholder and use the requested native medium font")
        command.setCompact(true, developer: true)
        check(readFont(editor)?.lfWeight == FW_NORMAL && fontFace(editor) == "Consolas",
              "apply the original developer command field's native monospaced font")
        command.setCompact(false)

        for character in "exa".utf16 { _ = SendMessageW(editor, UINT(WM_CHAR), WPARAM(character), 1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
            self.check(text.string == "example.invalid" && text.selectedRange == NSRange(location: 3, length: 12) &&
                       self.model.query == "exa", "the original Command field selects only the native inline completion suffix")
            self.key(VK_BACK, to: editor)
            self.check(text.string == "exa" && self.model.query == "exa" && !self.model.allowCompletion,
                       "Backspace drops the pending completion and keeps the typed query")
            self.key(0x5a, modifiers: [VK_CONTROL], to: editor)
            self.check(text.string.isEmpty && self.model.query.isEmpty && self.window.undoManager?.canRedo == true,
                       "Ctrl+Z undoes the grouped typing despite the original completion replacing the field text")
            self.key(0x5a, modifiers: [VK_CONTROL, VK_SHIFT], to: editor)
            self.check(text.string == "exa" && self.model.query == "exa", "Ctrl+Shift+Z restores the original typed query")
            self.checkCommands(editor)
        }
    }

    private func checkCommands(_ editor: HWND) {
        key(VK_UP, to: editor)
        key(VK_DOWN, to: editor)
        key(0x4A, modifiers: [VK_CONTROL], to: editor)
        key(0x4B, modifiers: [VK_CONTROL], to: editor)
        check(model.movements == [-1, 1, 1, -1], "native arrows and Ctrl+J/K reach original list selection actions")
        key(VK_RETURN, to: editor)
        key(VK_RETURN, modifiers: [VK_SHIFT], to: editor)
        key(VK_RETURN, modifiers: [VK_CONTROL], to: editor)
        key(VK_RETURN, modifiers: [VK_MENU], to: editor)
        key(VK_ESCAPE, to: editor)
        check(model.commands == ["open exa", "instant exa", "background exa", "split exa", "close"],
              "original submit routes receive Return, Shift-Return, Ctrl-Return, Alt-Return, and Escape")
        model.fieldText = "https://example.invalid/" + String(repeating: "long-path/", count: 30)
        model.fieldTextVersion += 1
        command.update()
        DispatchQueue.main.async {
            let selection = self.command.field.currentEditor()?.selectedRange
            self.check(selection == NSRange(location: 0, length: self.model.fieldText.utf16.count),
                       "original command prefill selects the complete native UTF-16 range")
            self.finish()
        }
    }

    private func key(_ code: Int32, modifiers: [Int32] = [], to editor: HWND) {
        var state = [UInt8](repeating: 0, count: 256)
        guard GetKeyboardState(&state) else { return }
        var modified = state
        for modifier in modifiers { modified[Int(modifier)] |= 0x80 }
        guard SetKeyboardState(&modified) else { return }
        defer { _ = SetKeyboardState(&state) }
        _ = SendMessageW(editor, UINT(WM_KEYDOWN), WPARAM(code), 1)
    }

    private func readFont(_ editor: HWND) -> LOGFONTW? {
        guard let font = HGDIOBJ(bitPattern: UInt(truncatingIfNeeded: SendMessageW(editor, UINT(WM_GETFONT), 0, 0))) else { return nil }
        var record = LOGFONTW()
        guard GetObjectW(font, Int32(MemoryLayout<LOGFONTW>.size), &record) != 0 else { return nil }
        return record
    }

    private func fontFace(_ editor: HWND) -> String {
        guard var font = readFont(editor) else { return "" }
        return withUnsafeBytes(of: &font.lfFaceName) {
            guard let start = $0.bindMemory(to: UInt16.self).baseAddress else { return "" }
            return String(decodingCString: start, as: UTF16.self)
        }
    }

    private func usesCueColor(_ editor: HWND) -> Bool {
        _ = InvalidateRect(editor, nil, true)
        _ = UpdateWindow(editor)
        guard let dc = GetDC(editor) else { return false }
        defer { _ = ReleaseDC(editor, dc) }
        let gray: COLORREF = 0x00a3a3a3
        var rect = RECT()
        guard GetClientRect(editor, &rect) else { return false }
        for y in 1..<max(1, min(26, rect.bottom)) {
            for x in 1..<max(1, min(210, rect.right)) where GetPixel(dc, x, y) == gray {
                return true
            }
        }
        return false
    }

    private func check(_ passed: Bool, _ name: String) {
        results.append((passed ? "PASS " : "FAIL ") + name)
    }

    private func finish() {
        let success = results.count == 10 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = CommandChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
