import AppKit
import Foundation
import StatusBarProbe
import WinSDK
import ucrt

@MainActor
private final class StatusBarCheck: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 650, height: 400),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let result: URL
    private var tray: MenuBarItem?
    private var owner: UnsafeMutableRawPointer?
    private var builds = 0
    private var selections: [String] = []
    private var output: [String] = []

    init(result: URL) { self.result = result }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = NSTextField(labelWithString: "Cra is testing its original menu in the Windows notification area.")
        view.frame = NSRect(x: 24, y: 130, width: 600, height: 30)
        window.contentView?.addSubview(view)
        check(PlatformWindow(window: window).open(title: "Cra verifies its system tray menu", maximized: true),
              "open the native verification window")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { self.addItem() }
    }

    private func addItem() {
        let handle = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        check(handle != nil && GetForegroundWindow() == handle && IsZoomed(handle) &&
              MonitorFromWindow(handle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
              MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "verification started maximized on the primary monitor")
        tray = MenuBarItem { [weak self] menu in self?.updateMenu(menu) }
        guard let owner = testStatusBarOwner() else {
            check(false, "the original MenuBarItem creates a native tray owner")
            finish()
            return
        }
        self.owner = owner
        check(testStatusBarRegistered(owner) != 0, "Explorer registered Cra’s generated template icon")
        clickItem()
    }

    private func updateMenu(_ menu: NSMenu) {
        builds += 1
        let action = Selector(StatusBarCheck.self, sender: NSMenuItem.self) { target, item in
            target.selections.append(item.title)
        }
        menu.addItem(withTitle: "Open Cra \(builds)", action: action, keyEquivalent: "n").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings", action: action, keyEquivalent: ",").target = self
    }

    private func clickItem(cancel: Bool = false) {
        guard let owner, testStatusBarBegin(owner, cancel ? 1 : 0) != 0 else {
            check(false, "monitor the notification-area menu")
            finish()
            return
        }
        waitForMenu(previous: selections.count, cancel: cancel, attempts: 23)
    }

    private func waitForMenu(previous: Int, cancel: Bool, attempts: Int) {
        if testStatusBarFinished() == 0, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) {
                self.waitForMenu(previous: previous, cancel: cancel, attempts: attempts - 1)
            }
            return
        }
        guard let owner else { return }
        let receipt = testStatusBarEnd(owner)
        let current = previous + 1
        check(receipt.iconOnPrimary != 0 && receipt.popupVisible != 0 && receipt.menuItems == 3 && receipt.sentInput != 0,
              "the primary system tray click opens Cra’s native menu (\(receipt))")
        if cancel {
            check(builds == current && selections.count == previous &&
                  GetForegroundWindow() != owner.assumingMemoryBound(to: HWND__.self),
                  "Escape dismisses the menu without invoking a Cra action or keeping foreground focus")
            finish()
            return
        }
        check(builds == current && selections.last == "Open Cra \(current)",
              "the menu delegate rebuilds current actions and dispatches the chosen item")
        guard selections.count == current else { finish(); return }
        if previous == 0 {
            check(testStatusBarExplorerRestart(owner) != 0 && testStatusBarRegistered(owner) != 0,
                  "the icon re-registers when the shell sends TaskbarCreated")
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { self.clickItem() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { self.clickItem(cancel: true) }
        }
    }

    private func check(_ passed: Bool, _ message: String) { output.append((passed ? "PASS " : "FAIL ") + message) }

    private func finish() {
        tray?.remove()
        tray = nil
        if let owner {
            check(testStatusBarRegistered(owner) == 0 && testStatusBarOwner() == nil,
                  "removing the original item removes its shell icon and owner window")
        }
        let passed = output.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { output.append("PASS framework integration finished") }
        try? (output.joined(separator: "\n") + "\n").write(to: result, atomically: true, encoding: .utf8)
        exit(passed ? 0 : 1)
    }
}

guard let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count else { exit(2) }
let result = URL(fileURLWithPath: CommandLine.arguments[index + 1])
MainActor.assumeIsolated {
    let check = StatusBarCheck(result: result)
    NSApplication.shared.delegate = check
    NSApplication.shared.run()
}
