import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
private final class PaintCountView: NSView {
    var drawCount = 0
    var lastDrawnSize = NSSize.zero
    override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        lastDrawnSize = bounds.size
    }
}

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

    private func isTopmost(_ window: NSWindow) -> Bool {
        guard let handle = hwnd(window) else { return false }
        return (GetWindowLongPtrW(handle, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOPMOST)) != 0
    }

    private func precedes(_ window: NSWindow, _ other: NSWindow) -> Bool {
        guard let first = hwnd(window), let last = hwnd(other) else { return false }
        var next = GetWindow(first, UINT(GW_HWNDNEXT))
        while let handle = next {
            if handle == last { return true }
            next = GetWindow(handle, UINT(GW_HWNDNEXT))
        }
        return false
    }

    private func checkLevels() {
        let first = NSWindow(contentRect: .init(x: 30, y: 90, width: 210, height: 135),
                             styleMask: [.titled], backing: .buffered, defer: true)
        let second = NSWindow(contentRect: .init(x: 70, y: 120, width: 210, height: 135),
                              styleMask: [.titled], backing: .buffered, defer: true)
        first.level = .floating
        check(first.level.rawValue == 3 && !first.isVisible, "prepare floating level without showing a window")
        first.orderFront(nil)
        second.orderFront(nil)
        check(isTopmost(first) && precedes(first, second) && GetForegroundWindow() == hwnd(root),
              "floating window opens above normal windows without taking focus")
        second.level = .floating
        first.orderBack(nil)
        check(isTopmost(first) && precedes(second, first), "orderBack stays inside the native topmost band")
        first.orderFront(nil)
        check(precedes(first, second), "orderFront raises inside the native topmost band")
        root.level = .floating
        root.addChildWindow(second, ordered: .above)
        second.level = .normal
        check(isTopmost(root) && isTopmost(second) && precedes(second, root),
              "a normal owned window inherits its floating parent's native band")
        root.removeChildWindow(second)
        check(isTopmost(root) && !isTopmost(second), "detach reapplies the child's own level without demoting its former parent")
        root.addChildWindow(second, ordered: .above)
        second.level = .floating
        root.level = .normal
        check(!isTopmost(root) && isTopmost(second) && precedes(second, root),
              "demoting the parent preserves an explicitly floating child")
        root.removeChildWindow(second)
        first.orderOut(nil)
        first.level = .normal
        check(!first.isVisible && !isTopmost(first), "changing a hidden window level preserves visibility")
        first.orderFront(nil)
        check(first.isVisible && !isTopmost(first) && precedes(second, first),
              "a hidden window reopens at its current level")
        first.close()
        second.close()
    }

    private func checkSiblingOrder() {
        let parent = NSWindow(contentRect: .init(x: 100, y: 100, width: 360, height: 260),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let sidebar = NSPanel(contentRect: .init(x: 110, y: 110, width: 180, height: 200),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let shadow = NSPanel(contentRect: .init(x: 105, y: 105, width: 190, height: 210),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let belowOne = NSPanel(contentRect: .init(x: 90, y: 90, width: 380, height: 280),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let belowTwo = NSPanel(contentRect: .init(x: 85, y: 85, width: 390, height: 290),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        [sidebar, shadow, belowOne, belowTwo].forEach { $0.hidesOnDeactivate = false }
        shadow.ignoresMouseEvents = true
        parent.orderFront(nil)
        parent.addChildWindow(sidebar, ordered: .above)
        parent.addChildWindow(shadow, ordered: .above)
        parent.addChildWindow(belowOne, ordered: .below)
        parent.addChildWindow(belowTwo, ordered: .below)
        sidebar.orderFront(nil)
        shadow.orderFront(nil)
        guard let parentHandle = hwnd(parent), let sidebarHandle = hwnd(sidebar), let shadowHandle = hwnd(shadow),
              hwnd(belowOne) != nil, hwnd(belowTwo) != nil else {
            check(false, "create sibling sidebar and shadow panels")
            parent.close()
            return
        }
        let foreground = GetForegroundWindow()
        check(GetWindow(sidebarHandle, UINT(GW_OWNER)) == parentHandle &&
              GetWindow(shadowHandle, UINT(GW_OWNER)) == parentHandle &&
              GetWindowLongPtrW(shadowHandle, GWL_EXSTYLE) & LONG_PTR(WS_EX_TRANSPARENT) != 0,
              "sidebar and mouse-transparent shadow are native siblings of the same owner")
        sidebar.order(.above, relativeTo: shadow.windowNumber)
        let belowOneFirst = precedes(belowOne, belowTwo)
        let belowTwoFirst = precedes(belowTwo, belowOne)
        func stable() -> Bool {
            precedes(sidebar, shadow) && precedes(shadow, parent) &&
            precedes(parent, belowOne) && precedes(parent, belowTwo) &&
            belowOneFirst != belowTwoFirst && precedes(belowOne, belowTwo) == belowOneFirst &&
            precedes(belowTwo, belowOne) == belowTwoFirst
        }
        check(stable() && GetForegroundWindow() == foreground,
              "relative ordering puts the interactive sidebar above its shadow without activation")

        var frame = RECT()
        _ = GetWindowRect(parentHandle, &frame)
        _ = SetWindowPos(parentHandle, nil, frame.left + 25, frame.top + 15, 0, 0,
                         UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE))
        check(stable() && GetForegroundWindow() == foreground,
              "moving the owner preserves sidebar, shadow and owner order")
        parent.orderFront(nil)
        check(stable() && GetForegroundWindow() == foreground,
              "ordering the owner front preserves sibling order without activation")
        _ = SetWindowPos(parentHandle, nil, frame.left + 50, frame.top + 30, 0, 0,
                         UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE))
        parent.orderFront(nil)
        check(stable() && GetForegroundWindow() == foreground,
              "repeated owner moves and reordering preserve both attached window groups")
        parent.close()
    }

    private func checkNativeMove() {
        let owner = NSWindow(contentRect: .init(x: 100, y: 100, width: 360, height: 260),
                             styleMask: [.titled], backing: .buffered, defer: false)
        func panel(_ x: CGFloat) -> NSPanel {
            NSPanel(contentRect: .init(x: x, y: 120, width: 120, height: 100),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        }
        let above = panel(120), below = panel(130), nested = panel(140)
        [above, below, nested].forEach { $0.hidesOnDeactivate = false }
        owner.orderFront(nil)
        owner.addChildWindow(above, ordered: .above)
        owner.addChildWindow(below, ordered: .below)
        above.addChildWindow(nested, ordered: .above)
        above.orderFront(nil)
        below.orderFront(nil)
        nested.orderFront(nil)
        defer { owner.close() }
        let windows: [NSWindow] = [owner, above, below, nested]
        let handles = windows.compactMap { hwnd($0) }
        guard handles.count == windows.count else {
            check(false, "create native windows for owner movement")
            return
        }
        func frame(_ handle: HWND) -> RECT? {
            var rect = RECT()
            return GetWindowRect(handle, &rect) ? rect : nil
        }
        let before = handles.compactMap { frame($0) }
        guard before.count == handles.count else {
            check(false, "read native frames before owner movement")
            return
        }
        let foreground = GetForegroundWindow()
        let order = windows.indices.flatMap { i in
            windows.indices.filter { $0 != i }.map { precedes(windows[i], windows[$0]) }
        }
        let visible = handles.map { IsWindowVisible($0) }
        let moved = SetWindowPos(handles[0], nil, before[0].left + 37, before[0].top + 23, 0, 0,
                                 UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE))
        let after = handles.compactMap { frame($0) }
        check(moved && after.count == before.count && zip(before, after).allSatisfy { old, new in
            new.left - old.left == 37 && new.top - old.top == 23 &&
            new.right - old.right == 37 && new.bottom - old.bottom == 23
        }, "native owner movement translates each attached window exactly once")
        let afterOrder = windows.indices.flatMap { i in
            windows.indices.filter { $0 != i }.map { precedes(windows[i], windows[$0]) }
        }
        check(visible.allSatisfy { $0 } && handles.map { IsWindowVisible($0) } == visible &&
              order == afterOrder && GetForegroundWindow() == foreground,
              "native owner movement preserves window visibility, stacking and foreground")
    }

    private func checkMoveExposurePaint(withBackdrop: Bool = false) {
        let window = NSWindow(contentRect: .init(x: 180, y: 160, width: 240, height: 180),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = PaintCountView(frame: .init(x: 0, y: 0, width: 240, height: 180))
        let previousBackdropSetting = NSVisualEffectView.systemAllowsDesktopBackdrop
        if withBackdrop {
            NSVisualEffectView.systemAllowsDesktopBackdrop = true
            window.isOpaque = false
            window.backgroundColor = .clear
            let material = NSVisualEffectView(frame: view.bounds)
            material.material = .sidebar
            material.blendingMode = .behindWindow
            material.state = .active
            view.addSubview(material)
        }
        window.contentView = view
        window.orderFront(nil)
        defer {
            window.close()
            if withBackdrop { NSVisualEffectView.systemAllowsDesktopBackdrop = previousBackdropSetting }
        }
        let surface = withBackdrop ? "desktop backdrop" : "opaque window"
        guard let handle = hwnd(window) else {
            check(false, "create native window for move exposure paint")
            return
        }
        view.setNeedsDisplay(view.bounds)
        _ = UpdateWindow(handle)
        check(view.drawCount > 0, "initial display draws the move exposure fixture (\(surface))")

        _ = SendMessageW(handle, UINT(WM_ENTERSIZEMOVE), 0, 0)
        let initial = view.drawCount
        _ = InvalidateRect(handle, nil, false)
        _ = UpdateWindow(handle)
        check(view.drawCount == initial, "native exposure during a move reuses retained pixels (\(surface))")

        view.setNeedsDisplay(view.bounds)
        _ = UpdateWindow(handle)
        let afterDirty = view.drawCount
        check(afterDirty > initial, "AppKit invalidation still redraws during a move (\(surface))")
        _ = InvalidateRect(handle, nil, false)
        _ = UpdateWindow(handle)
        check(view.drawCount == afterDirty, "subsequent move exposure reuses the refreshed pixels (\(surface))")

        _ = SendMessageW(handle, UINT(WM_EXITSIZEMOVE), 0, 0)
        let afterExit = view.drawCount
        view.setNeedsDisplay(view.bounds)
        _ = UpdateWindow(handle)
        check(view.drawCount > afterExit, "AppKit invalidation redraws after leaving move mode (\(surface))")
    }

    private func checkResizePreview() {
        let window = NSWindow(contentRect: .init(x: 180, y: 160, width: 240, height: 180),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = PaintCountView(frame: .init(x: 0, y: 0, width: 240, height: 180))
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        guard let handle = hwnd(window) else {
            check(false, "create native resize fixture")
            return
        }
        view.setNeedsDisplay(view.bounds)
        _ = UpdateWindow(handle)
        let initial = view.drawCount
        check(initial > 0, "initial resize fixture paint establishes retained pixels")

        var original = RECT(), before = RECT()
        _ = GetWindowRect(handle, &original)
        _ = GetClientRect(handle, &before)
        func grow(_ width: LONG, _ height: LONG) {
            var proposed = RECT(left: original.left, top: original.top,
                                right: original.right + width, bottom: original.bottom + height)
            withUnsafeMutablePointer(to: &proposed) {
                _ = SendMessageW(handle, UINT(WM_SIZING), WPARAM(WMSZ_BOTTOMRIGHT), LPARAM(Int(bitPattern: $0)))
            }
            _ = SetWindowPos(handle, nil, 0, 0, proposed.right - proposed.left, proposed.bottom - proposed.top,
                             UINT(SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE))
            _ = UpdateWindow(handle)
        }
        _ = SendMessageW(handle, UINT(WM_ENTERSIZEMOVE), 0, 0)
        grow(60, 40)
        var grown = RECT()
        _ = GetClientRect(handle, &grown)
        check(grown.right > before.right && grown.bottom > before.bottom && view.drawCount == initial,
              "native resizing changes the client size while reusing the previous paint")

        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while view.drawCount == initial && ProcessInfo.processInfo.systemUptime < deadline {
            var message = MSG()
            while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) { _ = DispatchMessageW(&message) }
            _ = UpdateWindow(handle)
            Sleep(5)
        }
        let afterPause = view.drawCount
        check(afterPause > initial && view.lastDrawnSize == view.bounds.size,
              "pausing a native resize redraws at the current size")

        grow(100, 70)
        check(view.drawCount == afterPause, "moving the resize edge again resumes the preview")
        _ = SendMessageW(handle, UINT(WM_EXITSIZEMOVE), 0, 0)
        _ = UpdateWindow(handle)
        check(view.drawCount > afterPause && view.lastDrawnSize == view.bounds.size,
              "leaving native resize redraws at the final size")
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

        checkLevels()
        checkSiblingOrder()
        checkNativeMove()
        checkMoveExposurePaint()
        checkMoveExposurePaint(withBackdrop: true)
        checkResizePreview()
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
        check(floating.level == .floating, "floating-panel setter also sets the Cocoa window level")
        floating.level = .normal
        check(floating.isFloatingPanel && !isTopmost(floating), "explicit window level overrides the panel setting")
        floating.isFloatingPanel = true
        check(isTopmost(floating), "assigning the panel setting again resets its window level")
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
