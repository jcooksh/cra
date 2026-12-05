import AppKit
import Foundation
import FrameworkTestSupport
import MenuInteractionSupport

@MainActor
private final class ProfileMenuTarget: NSMenuDelegate, NSMenuItemValidation {
    private(set) var selectedProfile: String?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let action = Selector(ProfileMenuTarget.self, sender: NSMenuItem.self) { target, item in
            target.selectedProfile = item.representedObject as? String
        }
        for name in ["Personal", "Managed"] {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == "Personal" ? .on : .off
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.representedObject as? String == "Personal"
    }
}

private func verifyOwnership(of menu: NSMenu) -> Bool {
    guard let parent = menu.items.first, let submenu = parent.submenu, submenu.supermenu === menu else { return false }
    let other = NSMenu()
    let item = NSMenuItem(title: "Temporary owner", action: nil, keyEquivalent: "")
    other.addItem(item)
    item.submenu = submenu
    guard item.submenu == nil else { return false }

    parent.submenu = nil
    guard submenu.supermenu == nil else { return false }
    item.submenu = submenu
    guard submenu.supermenu === other else { return false }
    let cycle = NSMenuItem(title: "Cycle", action: nil, keyEquivalent: "")
    cycle.submenu = other
    submenu.addItem(cycle)
    guard cycle.menu == nil else { return false }
    cycle.submenu = nil
    item.submenu = nil
    parent.submenu = submenu
    return submenu.supermenu === menu
}

@MainActor
private func run(result: URL?) -> Bool {
    let window = NSWindow()
    let content = NSView(frame: .zero)
    let anchor = NSView(frame: NSRect(x: 160, y: 120, width: 80, height: 60))
    window.contentView = content
    content.addSubview(anchor)
    let native = PlatformWindow(window: window)
    let startup = ProcessInfo.processInfo.systemUptime
    var succeeded = false
    var called: [String] = []
    var actions = SiteControlCenterActions()
    actions.clearCache = { called.append("clear cache") }
    actions.siteSettings = { called.append("site settings") }
    let menu = SiteControlCenterMenu.makeMenu(actions)
    var translateActions = TranslateActions()
    translateActions.translate = { called.append("translate \($0 ?? "default")") }
    translateActions.neverTranslateSite = { called.append("never translate") }
    translateActions.languageSettings = { called.append("language settings") }
    let available = PageTranslation(current: "en", languages: ["en", "zh-TW", "zh-CN"])
    let translate = TranslateOptionsMenu.makeMenu(state: available, actions: translateActions)
    let unavailable = TranslateOptionsMenu.makeMenu(state: PageTranslation(), actions: translateActions)

    func finish(_ message: String) {
        var lines = [message]
        if succeeded { lines.append("PASS framework integration finished") }
        let text = lines.joined(separator: "\n") + "\n"
        print(text, terminator: "")
        do {
            if let result { try text.write(to: result, atomically: true, encoding: .utf8) }
        } catch {
            print("FAIL saving receipt: \(error)")
            succeeded = false
        }
        native.close()
    }

    native.didResize = { size in anchor.frame.origin.y = size.height - 140 }
    native.didTick = {
        guard let handle = native.handle else { return }
        guard testIsForeground(handle) != 0, testWindowIsVisibleOnPrimary(handle) != 0 else {
            if ProcessInfo.processInfo.systemUptime - startup > 12 {
                finish("FAIL popup owner must be maximized, foreground, and on the primary monitor")
            }
            return
        }
        native.setTimer(milliseconds: 0)
        let location = NSPoint(x: 20, y: 40)
        let point = anchor.convert(location, to: nil)
        let x = Int32((point.x * native.scale).rounded())
        let y = Int32(((native.size.height - point.y) * native.scale).rounded())
        @MainActor func probe(_ menu: NSMenu, row: Int32, submenuRow: Int32 = -1) -> (Bool, TestMenuReceipt)? {
            guard testMenuBegin(handle, row, submenuRow, x, y) != 0 else { return nil }
            let selected = menu.popUp(positioning: nil, at: location, in: anchor)
            return (selected, testMenuEnd(handle))
        }
        // Test Escape, then reopen the same menu and click the original All Site Settings row.
        for row: Int32 in [-1, 10] {
            guard let (selected, proof) = probe(menu, row: row) else {
                finish("FAIL installing native menu probe")
                return
            }
            let expectedSeparators: UInt32 = (1 << 3) | (1 << 6) | (1 << 9)
            guard proof.count == 11, proof.separators == expectedSeparators,
                  proof.disabledRows & ~expectedSeparators == 1 << 5, proof.unicodeTitle != 0,
                  proof.visible != 0, proof.anchorMatches != 0, proof.destroyed != 0, proof.sentInput != 0,
                  selected == (row >= 0), called == (row < 0 ? [] : ["site settings"]) else {
                finish("FAIL native popup row \(row), returned \(selected), callbacks \(called), receipt \(proof)")
                return
            }
        }
        guard verifyOwnership(of: translate) else {
            finish("FAIL submenu must have one parent and reject cycles")
            return
        }
        for childRow: Int32 in [-1, 1] {
            let hasLanguages = childRow >= 0
            guard let (selected, proof) = probe(hasLanguages ? translate : unavailable,
                                                row: hasLanguages ? 0 : -1, submenuRow: childRow) else {
                finish("FAIL installing native submenu probe")
                return
            }
            let expectedCalls = hasLanguages ? ["site settings", "translate zh-TW"] : ["site settings"]
            guard proof.count == 4, proof.separators == 1 << 2, proof.disabledRows & 1 == (hasLanguages ? 0 : 1),
                  proof.visible != 0, proof.anchorMatches != 0, proof.sentInput != 0,
                  proof.submenuCount == (hasLanguages ? 2 : 0), proof.submenuOpened == (hasLanguages ? 1 : 0),
                  !hasLanguages || proof.chineseLabels != 0, proof.destroyed != 0, proof.submenuDestroyed != 0,
                  selected == hasLanguages, called == expectedCalls else {
                finish("FAIL native submenu row \(childRow), returned \(selected), callbacks \(called), receipt \(proof)")
                return
            }
        }
        let profileTarget = ProfileMenuTarget()
        let profiles = NSMenu(title: "Profiles")
        profiles.delegate = profileTarget
        guard profiles.items.isEmpty, let (selected, profileProof) = probe(profiles, row: 0),
              selected, profileProof.count == 2, profileProof.checkedRows == 1,
              profileProof.disabledRows == 2, profileProof.destroyed != 0,
              profileTarget.selectedProfile == "Personal" else {
            finish("FAIL delegate-updated profile menu state or sender dispatch")
            return
        }
        succeeded = true
        finish("PASS native Site Control Center More menu on the foreground primary display\n"
            + "PASS original Unicode rows, separators, disabled New Boost, and view anchor\n"
            + "PASS Escape dispatched nothing, reopening and clicking All Site Settings dispatched once\n"
            + "PASS Choose Another Language disabled without choices and dispatched Chinese (Traditional) when enabled\n"
            + "PASS submenu ownership, cycle rejection and destruction of native root and child handles\n"
            + "PASS native menu updates, checkmarks, validation and sender payload")
    }
    guard native.open(title: "Cra Site Control Center and Translate Options menus", maximized: true) else { return false }
    native.setTimer(milliseconds: 250)
    return PlatformWindow.run() == 0 && succeeded
}

let arguments = CommandLine.arguments
let result = arguments.firstIndex(of: "--result").flatMap { index in
    arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1]) : nil
}
if arguments.contains("--result") && result == nil { exit(1) }
exit(MainActor.assumeIsolated { run(result: result) } ? 0 : 1)
