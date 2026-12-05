import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class ChildWindowChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let root = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let parent = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 560, height: 400),
                                  styleMask: [.titled], backing: .buffered, defer: false)
    private let above = NSWindow(contentRect: NSRect(x: 110, y: 110, width: 200, height: 170),
                                 styleMask: [], backing: .buffered, defer: false)
    private let below = NSWindow(contentRect: NSRect(x: 65, y: 65, width: 600, height: 435),
                                 styleMask: [], backing: .buffered, defer: false)
    private var results: [String] = []
    private var mainChanges: [String] = []

    private func hwnd(_ window: NSWindow) -> HWND? {
        window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
    }

    private func check(_ passed: Bool, _ name: String) {
        results.append((passed ? "PASS " : "FAIL ") + name)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let foreground = PlatformWindow(window: root)
        check(foreground.open(title: "Cra child-window ownership", maximized: true),
              "create dedicated maximized foreground window")
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { self.attachChildren() }
    }

    private func attachChildren() {
        let rootHandle = hwnd(root)
        check(rootHandle != nil && GetForegroundWindow() == rootHandle &&
              IsZoomed(rootHandle) && MonitorFromWindow(rootHandle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "native fixture on primary foreground desktop")
        let probe = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 240, height: 120),
                             styleMask: [.titled], backing: .buffered, defer: false)
        probe.alphaValue = 0.5
        probe.orderBack(nil)
        func order() -> [Int] { (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue) }
        if let handle = hwnd(probe), let foreground = order().firstIndex(of: root.windowNumber),
           let background = order().firstIndex(of: probe.windowNumber) {
            let center = NotificationCenter.default
            let became = center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: nil) { [weak self] note in
                MainActor.assumeIsolated { if let w = note.object as? NSWindow { self?.mainChanges.append("+\(w.windowNumber)") } }
            }
            let resigned = center.addObserver(forName: NSWindow.didResignMainNotification, object: nil, queue: nil) { [weak self] note in
                MainActor.assumeIsolated { if let w = note.object as? NSWindow { self?.mainChanges.append("-\(w.windowNumber)") } }
            }
            root.makeMain()
            mainChanges.removeAll()
            probe.makeMain()
            probe.makeMain()
            check(app.mainWindow === probe && probe.isMainWindow && app.keyWindow === root && GetForegroundWindow() == rootHandle,
                  "makeMain changes the document window without taking keyboard focus")
            root.makeMain()
            check(mainChanges == ["-\(root.windowNumber)", "+\(probe.windowNumber)", "-\(probe.windowNumber)", "+\(root.windowNumber)"],
                  "resign and become-main notifications follow actual document transitions exactly once")
            center.removeObserver(became)
            center.removeObserver(resigned)
            var opacity: BYTE = 0
            var flags: DWORD = 0
            check(foreground < background && GetForegroundWindow() == rootHandle,
                  "new window first appeared behind existing windows without activation")
            check(GetLayeredWindowAttributes(handle, nil, &opacity, &flags) && flags & DWORD(LWA_ALPHA) != 0 && opacity == 128,
                  "pre-show fractional opacity reached the Windows compositor")
            let own = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(probe.windowNumber))
            let frame = own?.first?[kCGWindowBounds] as? [String: Double]
            check(own?.count == 1 && own?.first?[kCGWindowOwnerPID] as? Int == Int(GetCurrentProcessId()) &&
                  (own?.first?[kCGWindowAlpha] as? Double).map { abs($0 - 0.5) < 0.01 } == true &&
                  (frame?["Width"] ?? 0) > 0 && (frame?["Height"] ?? 0) > 0,
                  "window server reports the real owner, composited bounds and alpha")
            let over = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, CGWindowID(probe.windowNumber))
            let upperIDs = over?.compactMap { $0[kCGWindowNumber] as? Int } ?? []
            check(upperIDs.contains(root.windowNumber) && !upperIDs.contains(probe.windowNumber),
                  "window server returns exactly the side of the native stack above the anchor")
            probe.orderFront(nil)
            check(order().first == probe.windowNumber, "ordering a visible window to front updated native z-order")
            probe.orderBack(nil)
            check(order().last == probe.windowNumber, "ordering a visible window back preserved the original foreground")
            probe.alphaValue = 1
            check(GetWindowLongPtrW(handle, GWL_EXSTYLE) & LONG_PTR(WS_EX_LAYERED) == 0,
                  "restoring full opacity returned the window to ordinary composition")
            check(NSWindow.windowNumbers(options: [.allApplications, .allSpaces])?.contains(NSNumber(value: probe.windowNumber)) == true,
                  "native all-application window snapshot included the fixture")
            probe.orderOut(nil)
            check(!order().contains(probe.windowNumber), "ordered-out window disappeared from the visible snapshot")
            let hidden = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(probe.windowNumber))?.first
            check(hidden?["kCGWindowIsOnscreen"] as? Bool == false &&
                  CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)?.contains { $0[kCGWindowNumber] as? Int == probe.windowNumber } == false,
                  "the hidden HWND retains its identity and is absent from the on-screen window list")
        } else {
            check(false, "window snapshots include both visible fixture windows")
        }
        probe.close()
        parent.addChildWindow(above, ordered: .above)
        parent.addChildWindow(below, ordered: .below)
        above.addChildWindow(parent, ordered: .above)
        check(parent.parent == nil && above.parent === parent && below.parent === parent &&
              parent.childWindows?.count == 2 && !above.isVisible && !below.isVisible,
              "pending children stay hidden and attachment cycles are rejected")

        parent.title = "Cra panel parent"
        parent.orderFront(nil)
        guard let parentHandle = hwnd(parent), let aboveHandle = hwnd(above), let belowHandle = hwnd(below) else {
            check(false, "create native parent and both panels")
            finish()
            return
        }
        check(above.isVisible && below.isVisible &&
              GetWindow(aboveHandle, UINT(GW_OWNER)) == parentHandle &&
              GetWindow(belowHandle, UINT(GW_OWNER)) == nil &&
              GetWindow(parentHandle, UINT(GW_HWNDNEXT)) == belowHandle,
              "visible parent shows its owned above panel and ordered below panel")

        check(app.activationPolicy() == .regular, "regular application policy on launch")
        app.hide(nil)
        check(app.isHidden && !IsWindowVisible(rootHandle) && !IsWindowVisible(parentHandle) &&
              !IsWindowVisible(aboveHandle) && !IsWindowVisible(belowHandle) && above.parent === parent,
              "hiding the app preserves native windows and attachments while removing them from view")
        let later = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 160, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        _ = app.setActivationPolicy(.accessory)
        later.orderFront(nil)
        check(!later.isVisible && app.activationPolicy() == .accessory &&
              GetWindowLongPtrW(hwnd(later), GWL_EXSTYLE) & LONG_PTR(WS_EX_TOOLWINDOW) != 0,
              "a window created while hidden inherits the accessory taskbar policy")
        later.orderOut(nil)
        check(app.setActivationPolicy(.regular) &&
              GetWindowLongPtrW(parentHandle, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOOLWINDOW) == 0,
              "returning to regular policy restores taskbar eligibility")
        app.unhide(nil)
        check(!app.isHidden && root.isVisible && parent.isVisible && above.isVisible && below.isVisible &&
              !later.isVisible && IsZoomed(rootHandle),
              "unhide restores only requested windows and preserves maximization")
        later.close()

        var parentFrame = RECT(), aboveFrame = RECT(), belowFrame = RECT()
        _ = GetWindowRect(parentHandle, &parentFrame)
        _ = GetWindowRect(aboveHandle, &aboveFrame)
        _ = GetWindowRect(belowHandle, &belowFrame)
        _ = SetWindowPos(parentHandle, nil, parentFrame.left + 36, parentFrame.top + 27, 0, 0,
                         UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE))
        var movedAbove = RECT(), movedBelow = RECT()
        _ = GetWindowRect(aboveHandle, &movedAbove)
        _ = GetWindowRect(belowHandle, &movedBelow)
        check(movedAbove.left - aboveFrame.left == 36 && movedAbove.top - aboveFrame.top == 27 &&
              movedBelow.left - belowFrame.left == 36 && movedBelow.top - belowFrame.top == 27,
              "both native panels follow a parent move")

        parent.orderOut(nil)
        check(above.parent === parent && below.parent === parent &&
              !IsWindowVisible(aboveHandle) && !IsWindowVisible(belowHandle) &&
              !above.isVisible && !below.isVisible,
              "hiding a parent hides attached panels without detaching them")
        above.orderFront(nil)
        check(!IsWindowVisible(aboveHandle), "an attached panel cannot surface while its parent is hidden")
        parent.orderFront(nil)
        check(above.isVisible && below.isVisible, "ordering the parent in restores attached visibility")

        above.orderOut(nil)
        check(above.parent == nil && GetWindow(aboveHandle, UINT(GW_OWNER)) == nil && !above.isVisible,
              "ordering out a child clears AppKit and native ownership")
        parent.addChildWindow(above, ordered: .above)
        parent.removeChildWindow(above)
        check(above.parent == nil && GetWindow(aboveHandle, UINT(GW_OWNER)) == nil && above.isVisible,
              "explicit detach preserves the visible reusable native panel")
        parent.addChildWindow(above, ordered: .above)
        parent.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) {
            self.check(self.parent.nativeWindowHandle == nil && self.parent.childWindows == nil &&
                       self.above.parent == nil && self.below.parent == nil &&
                       self.above.nativeWindowHandle == nil && self.below.nativeWindowHandle == nil,
                       "closing a parent clears both kinds of native attachment")
            self.finish()
        }
    }

    private func finish() {
        let success = results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = ChildWindowChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
