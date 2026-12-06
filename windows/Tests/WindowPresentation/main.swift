import AppKit
import Dispatch
import Foundation
import WinHost
import WinSDK

@MainActor private final class EventWindow: NSWindow {
    var seen: [UInt16] = []

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            seen.append(event.keyCode)
            if event.keyCode == 53 { return }
        }
        super.sendEvent(event)
    }
}

@MainActor private final class KeyReceiver: NSView {
    var keys: [UInt16] = []
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
}

@MainActor
final class WindowPresentationChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 100, y: 140, width: 740, height: 500),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    private var results: [String] = []
    private var pickedRow: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainWindowPresentation.configure(window)
        let shown = PlatformWindow(window: window).open(title: window.title, maximized: true)
        check(shown && window.title == "Cra" && window.minSize == NSSize(width: 640, height: 420),
              "use the original browser window configuration")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) {
            Task { await self.exercise() }
        }
    }

    private func exercise() async {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "main maximized foreground desktop")
            finish()
            return
        }
        let style = GetWindowLongPtrW(hwnd, GWL_STYLE)
        let controls: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        check(style & LONG_PTR(WS_CAPTION) == LONG_PTR(WS_CAPTION) && controls.allSatisfy {
            guard let button = window.standardWindowButton($0) else { return false }
            return !button.isHidden && !button.frame.isEmpty
        }, "Windows owns the genuine caption and its standard controls")
        var info = MINMAXINFO()
        withUnsafeMutablePointer(to: &info) { _ = SendMessageW(hwnd, UINT(WM_GETMINMAXINFO), 0, LPARAM(Int(bitPattern: $0))) }
        let scale = CGFloat(GetDpiForWindow(hwnd)) / 96
        check(CGFloat(info.ptMinTrackSize.x) >= 640 * scale && CGFloat(info.ptMinTrackSize.y) > 420 * scale,
              "native resize limit includes DPI and nonclient caption")
        _ = ShowWindow(hwnd, SW_RESTORE)
        let undersized = NSRect(origin: window.frame.origin, size: NSSize(width: 250, height: 160))
        window.setFrame(undersized, display: true)
        check(abs(window.frame.width - 640) < 2 && abs(window.frame.height - 420) < 2,
              "programmatic content resize is clamped on the real HWND")

        let unlocked = NSWorkspace.shared.windowsSessionIsLocked == false
        let observer = "CraSessionLockObserver".withCString(encodedAs: UTF16.self) { name -> HWND? in
            var previous: HWND? = nil
            while let candidate = FindWindowExW(nil, previous, name, nil) {
                var owner: DWORD = 0
                _ = GetWindowThreadProcessId(candidate, &owner)
                if owner == GetCurrentProcessId() { return candidate }
                previous = candidate
            }
            return nil
        }
        check(unlocked && observer.map { !IsWindowVisible($0) } == true,
              "Windows reports this interactive session unlocked and installs a hidden observer")
        if let observer {
            var session: DWORD = 0
            let belongs = ProcessIdToSessionId(GetCurrentProcessId(), &session)
            _ = SendMessageW(observer, UINT(WM_WTSSESSION_CHANGE), WPARAM(0x7), LPARAM(session))
            check(belongs && NSWorkspace.shared.windowsSessionIsLocked == false,
                  "a session notification refreshes from Windows instead of trusting a message payload")
            craStopObservingSessionLock()
            check(!IsWindow(observer), "session observer unregisters and destroys its native window")
        }
        exerciseTaggedRows()
        exerciseBackgroundDrag(hwnd)
        exerciseNativeHitTests()
        await exerciseNativeCursors()
        exerciseWindowEvents()
        exerciseWindowLifetime()
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func exerciseBackgroundDrag(_ hwnd: HWND) {
        let button = NSButton(frame: NSRect(x: 120, y: 130, width: 95, height: 55))
        window.contentView?.addSubview(button)
        defer { button.removeFromSuperview() }
        func hit(_ point: NSPoint) -> LRESULT {
            let scale = CGFloat(GetDpiForWindow(hwnd)) / 96
            var physical = POINT(x: Int32((point.x * scale).rounded()),
                                 y: Int32(((window.frame.height - point.y) * scale).rounded()))
            guard ClientToScreen(hwnd, &physical) else { return 0 }
            let packed = UInt32(UInt16(truncatingIfNeeded: physical.x)) |
                         UInt32(UInt16(truncatingIfNeeded: physical.y)) << 16
            return SendMessageW(hwnd, UINT(WM_NCHITTEST), 0, LPARAM(packed))
        }
        let openSpace = NSPoint(x: 50, y: 160)
        let onButton = CGPoint(x: button.frame.midX, y: button.frame.midY)
        check(hit(openSpace) == HTCLIENT, "background leaves input in the client by default")
        window.isMovableByWindowBackground = true
        check(hit(openSpace) == HTCAPTION && hit(onButton) == HTCLIENT,
              "native background dragging uses window move while keeping button input")
        window.isMovable = false
        check(hit(openSpace) == HTCLIENT, "immovable windows decline background dragging immediately")
        window.isMovable = true
        window.isMovableByWindowBackground = false
    }

    private func exerciseNativeHitTests() {
        let point = window.convertPoint(toScreen: CGPoint(x: 80, y: 90))
        let overlay = NSPanel(contentRect: CGRect(x: point.x - 20, y: point.y - 20, width: 140, height: 90),
                              styleMask: .borderless, backing: .buffered, defer: false)
        overlay.level = .floating
        overlay.orderFront(nil)
        check(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == overlay.windowNumber,
              "native screen hit finds the frontmost overlapping window")
        check(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: overlay.windowNumber) == window.windowNumber,
              "below-window lookup follows the Win32 desktop z order")
        overlay.ignoresMouseEvents = true
        check(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber &&
              NSWindow.windowNumber(at: CGPoint(x: 1_000_000, y: 1_000_000), belowWindowWithWindowNumber: 0) == 0,
              "native hit passes through a mouse-transparent window and rejects off-desktop points")
        overlay.close()
    }

    private func exerciseNativeCursors() async {
        let saved = NSCursor.current
        var restore = POINT()
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetCursorPos(&restore) else {
            check(false, "read the physical pointer position before the cursor test")
            return
        }
        var location = POINT(x: 80, y: 95)
        guard ClientToScreen(hwnd, &location), SetCursorPos(location.x, location.y) else {
            check(false, "position pointer inside the owned test window")
            return
        }
        defer {
            saved.set()
            _ = SetCursorPos(restore.x, restore.y)
        }
        await cursorDisplayTurn()
        NSCursor.iBeam.set()
        await cursorDisplayTurn()
        let system = NSCursor.currentSystem
        check(system?.kind == .iBeam && system?.image.size.width ?? 0 > 0,
              "live Windows cursor query returns the actual I-beam and its image")

        let image = NSImage(size: CGSize(width: 23, height: 19), flipped: false) { bounds in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        let custom = NSCursor(image: image, hotSpot: CGPoint(x: 5, y: 13))
        custom.set()
        await cursorDisplayTurn()
        let actual = NSCursor.currentSystem
        let realizedTop = actual.map { $0.hotSpot.y / max(1, $0.image.size.height) } ?? -1
        check(actual?.kind == .custom && abs(realizedTop - 13.0 / 19.0) < 0.045 &&
              custom.hotSpot == CGPoint(x: 5, y: 13), "custom cursor preserves its top-left hotspot at native DPI")

        NSCursor.hide()
        NSCursor.hide()
        NSCursor.unhide()
        await cursorDisplayTurn()
        let stillHidden = NSCursor.currentSystem == nil
        NSCursor.unhide()
        await cursorDisplayTurn()
        check(stillHidden && NSCursor.currentSystem != nil, "cursor hide and unhide keep a balanced nesting count")
    }

    private func cursorDisplayTurn() async {
        // GetCursorInfo follows the displayed system pointer after input dispatch.
        try? await Task.sleep(nanoseconds: 80_000_000)
    }

    private func exerciseWindowEvents() {
        let frame = NSRect(x: 120, y: 120, width: 260, height: 160)
        let eventWindow = EventWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        let responder = KeyReceiver(frame: NSRect(origin: .zero, size: frame.size))
        eventWindow.contentView = responder
        eventWindow.makeKeyAndOrderFront(nil)
        guard let handle = eventWindow.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              eventWindow.makeFirstResponder(responder) else {
            check(false, "open event test window with a first responder")
            return
        }
        var monitored: [UInt16] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.window === eventWindow { monitored.append(event.keyCode) }
            return event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            eventWindow.close()
        }
        _ = SendMessageW(handle, UINT(WM_KEYDOWN), WPARAM(VK_ESCAPE), 1)
        _ = SendMessageW(handle, UINT(WM_KEYUP), WPARAM(VK_ESCAPE), 1)
        check(monitored == [53] && eventWindow.seen == [53] && responder.keys.isEmpty,
              "native input offers Escape to the local monitor and the window override before its responder")
        guard let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: eventWindow.windowNumber, context: nil,
                                            characters: " ", charactersIgnoringModifiers: " ",
                                            isARepeat: false, keyCode: 49) else { return }
        NSApplication.shared.sendEvent(space)
        check(monitored == [53, 49] && eventWindow.seen == [53, 49] && responder.keys == [49],
              "application delivery filters once and subclass super forwards to the actual responder")
        eventWindow.sendEvent(space)
        check(monitored == [53, 49] && eventWindow.seen == [53, 49, 49] && responder.keys == [49, 49],
              "direct window delivery reaches the subclass and first responder")
    }

    private func exerciseTaggedRows() {
        let menu = NSView(frame: NSRect(x: 20, y: 20, width: 230, height: 80))
        let row = NSButton(title: "Back to previous page", target: self, action:
            Selector(WindowPresentationChecks.self, sender: NSButton.self) { target, sender in target.pickedRow = sender.tag })
        check(menu.tag == -1 && row.tag == -1 && NSTextField().tag == 0, "AppKit default view and control tags")
        row.tag = 4
        menu.addSubview(row)
        window.contentView?.addSubview(menu)
        menu.setAccessibilityRole(.menu)
        row.setAccessibilityRole(.menuItem)
        check(menu.viewWithTag(4) === row && menu.viewWithTag(-1) === menu && menu.viewWithTag(99) == nil,
              "find a menu row by its tag in the view hierarchy")
        check(row.accessibilityPerformPress() && pickedRow == 4 && menu.accessibilityRole() == .menu &&
              row.accessibilityRole() == .menuItem, "an accessible menu action delivers the selected row tag")
        menu.removeFromSuperview()
    }

    private func exerciseWindowLifetime() {
        let app = NSApplication.shared
        let frame = NSRect(x: 120, y: 120, width: 260, height: 160)
        let disposable = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        check(disposable.isReleasedWhenClosed && app.windows.contains { $0 === disposable } &&
              !app.orderedWindows.contains { $0 === disposable }, "unshown windows are registered outside native z-order")
        disposable.orderFront(nil)
        disposable.close()
        let panel = NSPanel(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        check(!panel.isReleasedWhenClosed, "panels default to reuse")
        let content = panel.contentView
        panel.orderFront(nil)
        panel.close()
        let owned = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        let controller = NSWindowController(window: owned)
        controller.close()
        check(!owned.isReleasedWhenClosed && controller.window === owned && app.windows.contains { $0 === owned },
              "assigning a window controller preserves its window across close")

        // Win32 dispatches a posted close request on its next message-loop turn.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [panel] in
            self.check(!disposable.isReleasedWhenClosed && !app.windows.contains { $0 === disposable } &&
                       disposable.nativeWindowHandle == nil, "closing a disposable window releases its application registration")
            self.check(app.windows.contains { $0 === panel } && panel.nativeWindowHandle == nil &&
                       !app.orderedWindows.contains { $0 === panel }, "retained closed panel stays registered without a native window")
            panel.orderFront(nil)
            self.check(panel.nativeWindowHandle != nil && panel.contentView === content &&
                       app.windows.filter { $0 === panel }.count == 1, "reopening a panel reuses its content and registration")
            panel.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak panel] in
                self.check(panel == nil, "application registry releases closed panels with their last Swift owner")
                self.finish()
            }
        }
    }

    private func finish() {
        let success = results.count == 29 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = WindowPresentationChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
