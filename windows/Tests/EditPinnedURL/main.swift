import AppKit
import Foundation
import WinSDK

@MainActor
private final class EditPinnedURLChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 120, y: 90, width: 620, height: 430),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let saved = "https://example.com/original"
    private var recorded: [String] = []
    private var lines: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Edit Pinned URL verification"
        window.makeKeyAndOrderFront(nil)
        later { self.verifyInvalidInput() }
    }

    private func show() -> DialogPanel? {
        guard DialogPanel.present(over: window, { close in
            EditPinnedURLDialog(url: saved, onSave: { [weak self] address in
                self?.recorded.append(address)
                close()
            }, onCancel: close)
        }) else { return nil }
        return window.attachedSheet as? DialogPanel
    }

    private func verifyInvalidInput() {
        guard let panel = show() else { return stop("the original dialog was presented as a sheet") }
        expect(window.attachedSheet === panel && abs((panel.contentView?.frame.width ?? 0) - 393) < 1,
               "the original dialog uses its sheet and 393-point card")
        later {
            guard let field = self.field(panel), let cancel = self.button("Cancel", in: panel),
                  self.button("Save", in: panel)?.isEnabled == true, self.ownsFocusedField(panel) else {
                return self.stop("the original editable field and both rendered buttons are present")
            }
            guard field.stringValue == self.saved, let cancelPoint = self.screenCenter(cancel, on: panel),
                  let safePoint = self.screenCenter(field, on: panel) else {
                return self.stop("the original saved URL and visible sheet controls")
            }
            _ = SetCursorPos(safePoint.x, safePoint.y)
            self.later {
                let before = self.sample(cancel, on: panel)
                _ = SetCursorPos(cancelPoint.x, cancelPoint.y)
                self.later {
                    let after = self.sample(cancel, on: panel)
                    self.expect(before != nil && after != nil && before != after,
                                "the original Cancel hover changes its painted tint")
                    guard self.replaceURL("look up pies", in: panel) else { return self.stop("the owned native field accepts typing") }
                    self.later { self.verifyInvalidReturn(panel) }
                }
            }
        }
    }

    private func verifyInvalidReturn(_ panel: DialogPanel) {
        expect(field(panel)?.stringValue == "look up pies" && button("Save", in: panel)?.isEnabled == false,
               "typing a search disables the original Save action (field \(field(panel)?.stringValue ?? "missing"), enabled \(String(describing: button("Save", in: panel)?.isEnabled)))")
        guard key(WORD(VK_RETURN), in: panel) else { return stop("Return reached the owned native field") }
        later {
            self.expect(self.recorded.isEmpty && self.window.attachedSheet === panel,
                        "Return cannot submit an invalid pinned destination")
            guard self.replaceURL("example.net/new", in: panel) else { return self.stop("the owned field accepts the valid URL") }
            self.later {
                guard self.button("Save", in: panel)?.isEnabled == true, self.key(WORD(VK_RETURN), in: panel) else {
                    return self.stop("a valid destination enables Save and Return reaches the real field (field \(self.field(panel)?.stringValue ?? "missing"), enabled \(String(describing: self.button("Save", in: panel)?.isEnabled)))")
                }
                self.later { self.verifyMouseSave() }
            }
        }
    }

    private func verifyMouseSave() {
        expect(recorded == ["https://example.net/new"] && window.attachedSheet == nil,
               "Return submits the normalized URL once and dismisses its sheet")
        guard let panel = show() else { return stop("the original dialog reopens after Return") }
        later {
            guard let save = self.button("Save", in: panel), let point = self.screenCenter(save, on: panel),
                  self.mouseClick(at: point, in: panel) else { return self.stop("the real Save button receives a pointer click") }
            self.later {
                self.expect(self.recorded == ["https://example.net/new", self.saved] && self.window.attachedSheet == nil,
                            "the original compound Save button accepts a native pointer click")
                guard let panel = self.show() else { return self.stop("the original dialog reopens again") }
                self.later {
                    guard self.key(WORD(VK_ESCAPE), in: panel) else { return self.stop("Escape reached the owned native field") }
                    self.later {
                        self.expect(self.recorded.count == 2 && self.window.attachedSheet == nil,
                                    "Escape takes the original Cancel action with no save")
                        self.finish()
                    }
                }
            }
        }
    }

    private func field(_ panel: DialogPanel) -> NSTextField? {
        find(in: panel.contentView) { ($0 as? NSTextField)?.isEditable == true ? $0 as? NSTextField : nil }
    }

    private func button(_ title: String, in panel: DialogPanel) -> NSButton? {
        find(in: panel.contentView) { ($0 as? NSButton)?.accessibilityLabel() == title ? $0 as? NSButton : nil }
    }

    private func find<Value>(in view: NSView?, _ match: (NSView) -> Value?) -> Value? {
        guard let view else { return nil }
        if let result = match(view) { return result }
        for child in view.subviews {
            if let result = find(in: child, match) { return result }
        }
        return nil
    }

    private func foreground(_ panel: DialogPanel) -> HWND? {
        guard let hwnd = panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), IsWindowVisible(hwnd) else { return nil }
        return hwnd
    }

    private func ownsFocusedField(_ panel: DialogPanel) -> Bool {
        guard let hwnd = foreground(panel), let focused = GetFocus() else { return false }
        return focused != hwnd && IsChild(hwnd, focused) && field(panel)?.currentEditor() != nil
    }

    private func clientPoint(_ point: NSPoint, in view: NSView, on panel: DialogPanel) -> POINT? {
        guard let hwnd = foreground(panel) else { return nil }
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return nil }
        let point = view.convert(point, to: nil)
        let scale = panel.backingScaleFactor
        return POINT(x: Int32((point.x * scale).rounded()), y: client.bottom - Int32((point.y * scale).rounded()))
    }

    private func sample(_ button: NSButton, on panel: DialogPanel) -> COLORREF? {
        guard let hwnd = foreground(panel),
              let point = clientPoint(NSPoint(x: button.bounds.minX + 8, y: button.bounds.midY), in: button, on: panel),
              let dc = GetDC(hwnd) else { return nil }
        defer { _ = ReleaseDC(hwnd, dc) }
        _ = UpdateWindow(hwnd)
        let color = GetPixel(dc, point.x, point.y)
        return color == 0xFFFFFFFF ? nil : color
    }

    private func screenCenter(_ view: NSView, on panel: DialogPanel) -> POINT? {
        guard let hwnd = foreground(panel),
              var point = clientPoint(NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view, on: panel),
              ClientToScreen(hwnd, &point) else { return nil }
        return point
    }

    private func mouseClick(at point: POINT, in panel: DialogPanel) -> Bool {
        guard foreground(panel) != nil, SetCursorPos(point.x, point.y) else { return false }
        var down = INPUT()
        down.type = DWORD(INPUT_MOUSE)
        down.mi.dwFlags = DWORD(MOUSEEVENTF_LEFTDOWN)
        var up = down
        up.mi.dwFlags = DWORD(MOUSEEVENTF_LEFTUP)
        var events = [down, up]
        return SendInput(2, &events, Int32(MemoryLayout<INPUT>.size)) == 2
    }

    private func key(_ key: WORD, in panel: DialogPanel) -> Bool {
        guard ownsFocusedField(panel) else { return false }
        var events = [keyboard(key), keyboard(key, release: true)]
        return SendInput(2, &events, Int32(MemoryLayout<INPUT>.size)) == 2
    }

    private func replaceURL(_ text: String, in panel: DialogPanel) -> Bool {
        guard ownsFocusedField(panel) else { return false }
        var events = [keyboard(WORD(VK_CONTROL)), keyboard(0x41), keyboard(0x41, release: true),
                      keyboard(WORD(VK_CONTROL), release: true)]
        for unit in text.utf16 {
            events.append(keyboard(0, unit: unit))
            events.append(keyboard(0, unit: unit, release: true))
        }
        return SendInput(UINT(events.count), &events, Int32(MemoryLayout<INPUT>.size)) == UINT(events.count)
    }

    private func keyboard(_ key: WORD, unit: UInt16? = nil, release: Bool = false) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_KEYBOARD)
        event.ki.wVk = key
        event.ki.wScan = unit ?? 0
        event.ki.dwFlags = (unit == nil ? 0 : DWORD(KEYEVENTF_UNICODE)) | (release ? DWORD(KEYEVENTF_KEYUP) : 0)
        return event
    }

    private func later(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(225), execute: work)
    }

    private func expect(_ condition: Bool, _ name: String) { lines.append((condition ? "PASS " : "FAIL ") + name) }

    private func stop(_ name: String) { expect(false, name); finish() }

    private func finish() {
        let passed = lines.count == 7 && lines.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { lines.append("PASS framework integration finished") }
        let text = lines.joined(separator: "\n") + "\n"
        print(text)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = EditPinnedURLChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
