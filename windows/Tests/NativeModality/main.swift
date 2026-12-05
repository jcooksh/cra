import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class ModalityChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let original = AppDelegate()
    private let owner = NSWindow(contentRect: .init(x: 0, y: 0, width: 760, height: 540),
                                 styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let other = NSWindow(contentRect: .init(x: 90, y: 90, width: 340, height: 260),
                                 styleMask: [.titled], backing: .buffered, defer: false)
    private let sheet = NSPanel(contentRect: .init(x: 0, y: 0, width: 310, height: 170),
                                styleMask: [.titled], backing: .buffered, defer: false)
    private let next = NSPanel(contentRect: .init(x: 0, y: 0, width: 300, height: 160),
                               styleMask: [.titled], backing: .buffered, defer: false)
    private var completed: [NSApplication.ModalResponse] = []
    private var results: [String] = []

    private func hwnd(_ window: NSWindow) -> HWND? {
        window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
    }

    private func check(_ passed: Bool, _ name: String) {
        results.append((passed ? "PASS " : "FAIL ") + name)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        check(PlatformWindow(window: owner).open(title: "Cra native modality", maximized: true),
              "create foreground host")
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { self.presentSheet() }
    }

    private func presentSheet() {
        let ownerHandle = hwnd(owner)
        check(ownerHandle != nil && ownerHandle == GetForegroundWindow() && IsZoomed(ownerHandle) &&
              MonitorFromWindow(ownerHandle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "use maximized primary interactive desktop")
        other.title = "Unrelated document"
        other.orderFront(nil)
        check(original.autoUpdateBlocker() == nil, "original updater allows an idle app")
        owner.beginSheet(sheet) { self.completed.append($0) }
        let sheetHandle = hwnd(sheet)
        check(sheetHandle != nil && GetWindow(sheetHandle, UINT(GW_OWNER)) == ownerHandle &&
              owner.attachedSheet === sheet && sheet.sheetParent === owner && sheet.isSheet &&
              sheet.isVisible && app.keyWindow === sheet && app.modalWindow == nil,
              "document sheet is a visible owned HWND and owns key focus")
        check(!IsWindowEnabled(ownerHandle) && IsWindowEnabled(hwnd(other)),
              "document modality disables its owner without blocking another document")
        check(original.autoUpdateBlocker() == "a dialog is open", "the exact updater guard blocks for the visible sheet")
        owner.orderOut(nil)
        check(!sheet.isVisible && original.autoUpdateBlocker() == nil, "hidden sheet owner no longer blocks restart")
        owner.makeKeyAndOrderFront(nil)
        check(sheet.isVisible && app.keyWindow === sheet && original.autoUpdateBlocker() == "a dialog is open",
              "returning owner restores visible sheet, key focus and updater guard")

        owner.beginSheet(next) { self.completed.append($0) }
        check(owner.sheets.count == 2 && owner.attachedSheet === sheet && !next.isVisible && completed.isEmpty,
              "a second sheet waits for the current one")
        owner.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        check(completed == [.alertFirstButtonReturn] && !sheet.isVisible && sheet.sheetParent == nil &&
              owner.attachedSheet === next && next.isVisible && !IsWindowEnabled(ownerHandle),
              "ending the first sheet returns its code and presents the queued sheet")
        owner.endSheet(next, returnCode: .cancel)
        check(completed == [.alertFirstButtonReturn, .cancel] && owner.attachedSheet == nil &&
              IsWindowEnabled(ownerHandle) && app.keyWindow === owner && original.autoUpdateBlocker() == nil,
              "ending the final sheet restores owner input and allows automatic updates")
        runOrdinaryModal()
    }

    private func runOrdinaryModal() {
        let modal = NSPanel(contentRect: .init(x: 160, y: 140, width: 300, height: 180),
                                styleMask: [.titled], backing: .buffered, defer: false)
        let host = PlatformWindow(window: modal)
        check(host.open(title: "Cra application modal"), "create ordinary modal HWND")
        let ownerHandle = hwnd(owner), unrelated = hwnd(other)
        _ = EnableWindow(unrelated, false)
        let newcomer = NSWindow(contentRect: .init(x: 40, y: 50, width: 180, height: 120),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        host.didTick = {
            host.setTimer(milliseconds: 0)
            newcomer.orderFront(nil)
            self.check(self.app.modalWindow === modal && self.original.autoUpdateBlocker() == "a dialog is open" &&
                       !IsWindowEnabled(ownerHandle) && !IsWindowEnabled(unrelated) &&
                       !IsWindowEnabled(self.hwnd(newcomer)) && IsWindowEnabled(self.hwnd(modal)),
                       "native events run inside app modality and all other windows stay disabled")
            self.app.stopModal(withCode: .alertSecondButtonReturn)
        }
        host.setTimer(milliseconds: 50)
        let returned = app.runModal(for: modal)
        check(returned == .alertSecondButtonReturn && app.modalWindow == nil && original.autoUpdateBlocker() == nil &&
              IsWindowEnabled(ownerHandle) && !IsWindowEnabled(unrelated) && IsWindowEnabled(hwnd(newcomer)),
              "stopModal returns the exact code and restores only its input blocks")
        host.didTick = nil
        _ = EnableWindow(unrelated, true)
        newcomer.close()
        modal.close()

        owner.beginSheet(sheet) { self.completed.append($0) }
        owner.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) {
            self.check(self.completed == [.alertFirstButtonReturn, .cancel, .cancel] &&
                       self.sheet.sheetParent == nil && self.owner.attachedSheet == nil &&
                       !self.sheet.isVisible && self.original.autoUpdateBlocker() == nil,
                       "closing a sheet owner cancels once and clears the update blocker")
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
    let checks = ModalityChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
