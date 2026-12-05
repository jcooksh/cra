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
