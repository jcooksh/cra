import AppKit
import Foundation
import WinSDK

@MainActor
private final class CreateProfileChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 100, y: 50, width: 630, height: 580),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let store: SidebarStore
    private let defaultSpace: Foundation.UUID
    private let choices: [Space]
    private var lines: [String] = []
    private var pointerDiagnostics: [String] = []
    private let profileName = "Fixture Research"

    init() {
        let store = SidebarStore(arcShowsToolbar: { nil })
        self.store = store
        defaultSpace = store.orderedSpaces[0].id
        for index in 1...8 {
            store.createSpace(title: "Test Space \(index)", emoji: "🌱", focus: false)
        }
        choices = store.orderedSpaces.filter { !store.isIncognito(space: $0.id) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Create Profile verification"
        window.makeKeyAndOrderFront(nil)
        later {
            guard DialogPanel.present(over: self.window, { close in
                NewProfileDialog(spaces: self.choices, ticked: [self.defaultSpace], onCreate: { name, spaces in
                    self.store.createProfile(name: name, forSpaces: spaces)
                    self.store.saveAll()
                    close()
                }, onCancel: close)
            }) else { return self.stop("the original Create Profile dialog opened") }
            self.later { self.checkName() }
        }
    }

    private func checkName() {
        guard let panel = panel(), button("Next", panel)?.isEnabled == false,
              let field = find(panel.contentView, matching: { ($0 as? NSTextField)?.isEditable == true ? $0 as? NSTextField : nil }),
              field.currentEditor() != nil, postKey(WORD(VK_RETURN), panel) else { return stop("the original name step owns the native editor") }
        later {
            self.expect(self.button("Next", panel)?.isEnabled == false && self.store.profiles.isEmpty,
                        "Return with an empty name stays on the original name step")
            guard self.type("  " + self.profileName + "  ", panel) else { return self.stop("typing reaches the native profile name field") }
            self.later {
                guard self.button("Next", panel)?.isEnabled == true, self.postKey(WORD(VK_RETURN), panel) else {
                    return self.stop("the original Next action enables when the name is typed")
                }
                self.later { self.checkSpaces(panel) }
            }
        }
    }

    private func checkSpaces(_ panel: DialogPanel) {
        guard let scroll = find(panel.contentView, matching: { $0 as? NSScrollView }),
              let first = button(choices[0].title, panel),
              let changed = button(choices[1].title, panel),
              button("Create Profile", panel) != nil else {
            return stop("the same sheet shows the original Spaces selection step")
        }
        expect(window.attachedSheet === panel && panel.frame.height > 500 && panel.frame.height < 508 &&
               scroll.documentVisibleRect.width < (scroll.documentView?.frame.width ?? 0),
               "the original Spaces page grows the sheet and horizontally clips its real cards")
        expect(first.accessibilityValue() as? String == "1" && changed.accessibilityValue() as? String == "0",
               "the originating Space starts selected and other Spaces start clear")
        guard click(first, panel) else { return stop("the first Space receives a native pointer click") }
        later {
            guard self.button(self.choices[0].title, panel)?.accessibilityValue() as? String == "0",
                  self.click(changed, panel) else { return self.stop("the originating Space unticks and a second Space can be selected") }
            self.later {
                let before = scroll.documentVisibleRect.minX
                guard self.button(self.choices[1].title, panel)?.accessibilityValue() as? String == "1",
                      self.scrollRight(scroll, panel) else { return self.stop("the selected card publishes its state and the row can scroll") }
                self.later {
                    let laterSpace = self.choices.last!
                    guard scroll.documentVisibleRect.minX > before,
                          let laterButton = self.button(laterSpace.title, panel),
                          self.click(laterButton, panel) else { return self.stop("physical horizontal wheel reaches the last Space") }
                    self.later {
                        self.expect(self.button(laterSpace.title, panel)?.accessibilityValue() as? String == "1",
                                    "the last Space can be selected after native horizontal scrolling")
                        guard self.button("Create Profile", panel)?.isEnabled == true,
                              self.postKey(WORD(VK_RETURN), panel) else {
                            return self.stop("Return reaches the original Create Profile action")
                        }
                        self.later { self.verifySaved(panel: panel) }
                    }
                }
            }
        }
    }

    private func verifySaved(panel: DialogPanel) {
        let doc = SidebarProfileFiles().sidebar.load(or: SidebarDocument.fresh)
        guard let profile = doc.profiles?.last else {
            return stop("the persisted document contains the created profile (in-memory profiles \(store.profiles.count), attached \(window.attachedSheet === panel))")
        }
        expect(window.attachedSheet == nil && doc.profiles?.count == 1 && profile.name == profileName &&
               Set(doc.spaces.filter { $0.profileID == profile.id }.map(\.id)) == [choices[1].id, choices.last!.id] &&
               doc.spaces.first(where: { $0.id == defaultSpace })?.profileID == nil,
               "Return creates one profile and the real store persists its trimmed name and only the two selected Spaces")
        finish()
    }

    private func panel() -> DialogPanel? { window.attachedSheet as? DialogPanel }

    private func button(_ title: String, _ panel: DialogPanel) -> NSButton? {
        find(panel.contentView) {
            guard let button = $0 as? NSButton, button.accessibilityLabel() == title else { return nil }
            return button
        }
    }

    private func find<Value>(_ view: NSView?, matching match: (NSView) -> Value?) -> Value? {
        guard let view else { return nil }
        if let result = match(view) { return result }
        for child in view.subviews {
            if let result = find(child, matching: match) { return result }
        }
        return nil
    }

    private func foreground(_ panel: DialogPanel) -> HWND? {
        guard let hwnd = panel.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), IsWindowVisible(hwnd) else { return nil }
        return hwnd
    }

    private func positionMouse(_ view: NSView, _ panel: DialogPanel) -> Bool {
        guard let hwnd = foreground(panel), view.window === panel, !view.visibleRect.isEmpty else { return false }
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return false }
        let at = NSPoint(x: view.visibleRect.midX, y: view.visibleRect.midY)
        let point = view.convert(at, to: nil)
        let scale = panel.backingScaleFactor
        var screen = POINT(x: Int32((point.x * scale).rounded()), y: client.bottom - Int32((point.y * scale).rounded()))
        guard ClientToScreen(hwnd, &screen), SetCursorPos(screen.x, screen.y) else { return false }
        var actual = POINT()
        _ = GetCursorPos(&actual)
        let hit = WindowFromPoint(actual)
        if hit != hwnd {
            var bounds = RECT()
            _ = GetWindowRect(hwnd, &bounds)
            var name = [WCHAR](repeating: 0, count: 128)
            let length = GetClassNameW(hit, &name, Int32(name.count))
            pointerDiagnostics.append("Native pointer wanted \(String(describing: view.accessibilityLabel())) at \(screen.x),\(screen.y), got \(actual.x),\(actual.y), class \(String(decoding: name.prefix(Int(max(0,length))), as: UTF16.self)), panel rect \(bounds), client \(client), panel frame \(panel.frame), scale \(scale), point \(point)")
            return false
        }
        return true
    }

    private func click(_ view: NSView, _ panel: DialogPanel) -> Bool {
        guard positionMouse(view, panel) else { return false }
        let at = view.convert(NSPoint(x: view.visibleRect.midX, y: view.visibleRect.midY), to: nil)
        guard panel.contentView?.hitTest(at) === view else {
            print("Pointer hit \(String(describing: panel.contentView?.hitTest(at))) at \(at), wanted \(view.accessibilityLabel() ?? "?") frame \(view.frame)")
            return false
        }
        var events = [mouse(DWORD(MOUSEEVENTF_LEFTDOWN)), mouse(DWORD(MOUSEEVENTF_LEFTUP))]
        return send(&events)
    }

    private func scrollRight(_ view: NSView, _ panel: DialogPanel) -> Bool {
        guard positionMouse(view, panel) else { return false }
        var events = [mouse(DWORD(MOUSEEVENTF_HWHEEL), data: 24 * 120)]
        return send(&events)
    }

    private func mouse(_ flags: DWORD, data: DWORD = 0) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_MOUSE)
        event.mi.dwFlags = flags
        event.mi.mouseData = data
        return event
    }

    private func postKey(_ key: WORD, _ panel: DialogPanel) -> Bool {
        guard foreground(panel) != nil else { return false }
        var events = [keyboard(key), keyboard(key, release: true)]
        return send(&events)
    }

    private func type(_ value: String, _ panel: DialogPanel) -> Bool {
        guard let hwnd = foreground(panel), let focused = GetFocus(), IsChild(hwnd, focused) else { return false }
        var events = value.utf16.flatMap { [keyboard(0, unit: $0), keyboard(0, unit: $0, release: true)] }
        return send(&events)
    }

    private func keyboard(_ key: WORD, unit: UInt16? = nil, release: Bool = false) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_KEYBOARD)
        event.ki.wVk = key
        event.ki.wScan = unit ?? 0
        event.ki.dwFlags = (unit == nil ? 0 : DWORD(KEYEVENTF_UNICODE)) | (release ? DWORD(KEYEVENTF_KEYUP) : 0)
        return event
    }

    private func send(_ events: inout [INPUT]) -> Bool {
        SendInput(UINT(events.count), &events, Int32(MemoryLayout<INPUT>.size)) == UINT(events.count)
    }

    private func later(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
    }

    private func expect(_ condition: Bool, _ name: String) { lines.append((condition ? "PASS " : "FAIL ") + name) }
    private func stop(_ name: String) { expect(false, name); finish() }

    private func finish() {
        let passed = lines.count == 5 && lines.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { lines.append("PASS framework integration finished") }
        let text = (lines + pointerDiagnostics).joined(separator: "\n") + "\n"
        print(text)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let data = FileManager.default.temporaryDirectory.appendingPathComponent("CraProfileFixture-" + Foundation.UUID().uuidString, isDirectory: true)
    let key = Array("CRA_DATA_DIR".utf16) + [0]
    let path = Array(data.path.utf16) + [0]
    guard key.withUnsafeBufferPointer({ name in path.withUnsafeBufferPointer {
        SetEnvironmentVariableW(name.baseAddress, $0.baseAddress)
    }}), ProcessInfo.processInfo.environment["CRA_DATA_DIR"] == data.path,
          AppPaths.supportDir == DataFolderPath.resolved(data) else { exit(2) }
    let test = CreateProfileChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
