"""Run with the built translate-button-actions executable as the sole argument."""
import subprocess
import sys
import tempfile
from pathlib import Path


APP_SOURCE = """import AppKit
final class Button: NSButton {
    init() {
        super.init(frame: .zero)
        target = self
        action = #selector(
            press(_:)
        )
        title = "Press"
    }
    @objc private func press(_ sender: NSButton) { title = sender.title }
}

final class MenuTarget: NSObject {
    @objc private func choose(_ sender: NSMenuItem) { print(sender.title) }
    static func menuItem() -> NSMenuItem {
        let handler = MenuTarget()
        let item = NSMenuItem(title: "Choose", action: #selector(choose(_:)), keyEquivalent: "")
        item.target = handler
        item.representedObject = handler
        return item
    }

    @objc private func leave() {}
    func addAction(to menu: NSMenu) {
        menu.addItem(withTitle: "Leave", action: #selector(leave), keyEquivalent: "").target = self
    }

    #if os(macOS)
    @objc private func cocoaOnly() { }
    func cocoaObserver() {
        self.perform(#selector(cocoaOnly))
    }
    #endif

    func newButton(_ icon: NSImage) -> NSButton {
        NSButton(image: icon, target: self, action: #selector(newSpace))
    }
    @objc private func newSpace() {}
    func foreignButton(_ owner: AnyObject) -> NSButton {
        NSButton(title: "Cancel", target: owner, action: #selector(leaveForeign))
    }
    @objc private func leaveForeign() {}
    func isCommit(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): return true
        default: return selector != #selector(AppKit.NSResponder.cancelOperation(_:))
        }
    }
    func sendUntouched() {
        NSApp.sendAction(#selector(NSResponder.insertNewline(_:)), to: nil, from: self)
    }

    @objc private func changed(_ note: Notification) { print(note.name) }
    @objc private func refresh() {}
    @objc private func untouchedNotification() {}
    func register(_ alternate: NSObject?) {
        let center = Foundation.NotificationCenter.default
        if alternate != nil {
            center.addObserver(self, selector: #selector(refresh), name: nil, object: alternate)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(MenuTarget.changed(_:)), name: nil, object: nil)
        if let center = alternate {
            center.addObserver(self, selector: #selector(untouchedNotification), name: nil, object: nil)
        }
    }

    @objc private func unsupported(_ sender: NSMenuItem) {}
    func observe(button: NSButton) {
        button.target = self
        button.action = #selector(unsupported(_:))
    }
}
"""


def translate(executable, source, output):
    return Path(subprocess.run(
        [executable, "--prepare-application", str(source), str(output)],
        check=True, capture_output=True, text=True,
    ).stdout.strip())


def main():
    executable = str(Path(sys.argv[1]).resolve())
    with tempfile.TemporaryDirectory() as directory:
        source = Path(directory) / "Original Actions.swift"
        output = Path(directory) / "Generated.swift"
        source.write_text(APP_SOURCE, encoding="utf-8")

        assert translate(executable, source, output) == output
        translated = output.read_text(encoding="utf-8")
        assert 'case AppKit.Selector("insertNewline:")' in translated
        assert 'selector != AppKit.Selector("cancelOperation:")' in translated
        assert 'sendAction(AppKit.Selector("insertNewline:"), to: nil, from: self)' in translated
        assert 'target: self, action: AppKit.Selector(' in translated
        assert '.newSpace()' in translated and '@objc private func newSpace()' not in translated
        assert 'target: owner, action: AppKit.Selector(MenuTarget.self) { target in target.leaveForeign() }' in translated
        assert translated.startswith("#sourceLocation(file: ")
        assert source.name in translated.splitlines()[0]
        assert "AppKit.Selector(Button.self, sender: AppKit.NSButton.self)" in translated
        assert "AppKit.Selector(MenuTarget.self, sender: AppKit.NSMenuItem.self)" in translated
        assert "@objc private func press" not in translated
        assert "@objc private func choose" not in translated
        assert "AppKit.Selector(MenuTarget.self) { target in target.leave() }" in translated
        assert "@objc private func leave()" not in translated
        assert "#selector(cocoaOnly)" in translated
        assert "@objc private func cocoaOnly" in translated
        assert "AppKit.Selector(MenuTarget.self) { target in target.refresh() }" in translated
        assert "sender: Foundation.NSNotification.self" in translated
        assert ".changed(note as Foundation.Notification)" in translated
        assert "@objc private func changed" not in translated
        assert "@objc private func refresh" not in translated
        assert "AppKit.Selector(MenuTarget.self) { target in target.untouchedNotification() }" in translated
        assert "@objc private func untouchedNotification" not in translated
        assert "AppKit.Selector(MenuTarget.self, sender: NSMenuItem.self)" in translated
        assert "@objc private func unsupported" not in translated
        original_method_line = next(i for i, line in enumerate(APP_SOURCE.splitlines()) if "private func press" in line)
        translated_method_line = next(i for i, line in enumerate(translated.splitlines()) if "private func press" in line)
        assert translated_method_line == original_method_line + 1

        before = output.stat().st_mtime_ns
        assert translate(executable, source, output) == output
        assert output.stat().st_mtime_ns == before

        untouched = APP_SOURCE[APP_SOURCE.index("    #if os(macOS)"):APP_SOURCE.index("    func newButton")]
        source.write_text("final class CocoaOnly {\n" + untouched + "}\n", encoding="utf-8")
        assert translate(executable, source, output) == source
        assert output.stat().st_mtime_ns == before

        source.write_text("""
final class CanvasPage: CraBrowser {
    func report() {
        self.delegate?.browser?(self, didChangeCommittedLoad: true)
        delegate?.browser?(self, handsOffNavigationToURL: url, method: "GET")
        delegate?.browser?(self, didReportBackgroundColor: "clear")
        other?.browser?(self, didChangeCommittedLoad: true)
    }
}
final class Unrelated {
    func report() { delegate?.browser?(self, didReportBackgroundColor: "clear") }
}
""", encoding="utf-8")
        assert translate(executable, source, output) == output
        adapted = output.read_text(encoding="utf-8")
        assert "self.delegate?.browser(self, didChangeCommittedLoad:" in adapted
        assert "delegate?.browser(self, handsOffNavigationToURL:" in adapted
        assert 'delegate?.browser(self, didReportBackgroundColor: "clear")' in adapted
        assert "other?.browser?(self, didChangeCommittedLoad:" in adapted
        assert 'func report() { delegate?.browser?(self, didReportBackgroundColor:' in adapted

        # Wave 2 compatibility coverage: @objc/@objcMembers, objectSpecifier, symbolic & extended #selector,
        # optional delegate methods, NSColor convenience init, AnyObject.responds.
        wave2 = Path(directory) / "Wave2.swift"
        wave2_out = Path(directory) / "Wave2.windows.swift"
        wave2.write_text("""import AppKit
@objc(WrapperName)
@objcMembers
final class ScriptWrapper: NSObject {
    @objc var id: String { "" }
    override var objectSpecifier: NSScriptObjectSpecifier? { nil }
}

final class Spring {
    func start(_ window: NSWindow) {
        let link = window.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ link: CADisplayLink) {}
}

struct Picker {
    func make(_ button: NSPopUpButton, coordinator: Coordinator) {
        button.target = coordinator
        button.action = #selector(Coordinator.pick(_:))
    }
    final class Coordinator: NSObject {
        @objc func pick(_ sender: NSPopUpButton) {}
    }
}

final class TakeOver: NSObject {
    @objc func fire(_ sender: Any?) {}
}

extension AppDelegate {
    func diag(_ menu: NSMenu, _ window: NSWindow) {
        RunLoop.main.perform(#selector(self.dismiss(_:)), target: self, argument: menu, order: 0, modes: [.default])
        _ = CraCEFRuntime.responds(to: #selector(CraCEFRuntime.uninstallExtension(_:profilePath:)))
        _ = (CraCEFRuntime.self as AnyObject).responds(to: NSSelectorFromString("appLinkInitiatingOrigin"))
        _ = NSMenuItem(title: "Take", action: #selector(TakeOver.fire(_:)), keyEquivalent: "")
        window.delegate?.windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        menu.delegate?.menuNeedsUpdate?(menu)
    }
    @objc private func dismiss(_ menu: NSMenu) {}
}

extension NSColor {
    convenience init?(hexString: String) { self.init(white: 0, alpha: 1) }
}
final class Box: NSObject {
    convenience init(flag: Bool) { self.init() }
}
""", encoding="utf-8")
        assert translate(executable, wave2, wave2_out) == wave2_out
        w2 = wave2_out.read_text(encoding="utf-8")
        assert "@objc" not in w2
        assert "#selector" not in w2
        assert "override var objectSpecifier" not in w2 and "var objectSpecifier: NSScriptObjectSpecifier?" in w2
        assert "AppKit.DisplayLinkSelector(Spring.self) { target, link in target.tick(link) }" in w2
        assert "AppKit.Selector(Coordinator.self, sender: NSPopUpButton.self)" in w2
        assert "MainActor.assumeIsolated { target.dismiss(sender) }" in w2
        assert 'CraCEFRuntime.responds(to: AppKit.Selector("uninstallExtension:profilePath:"))' in w2
        assert 'CraCEFRuntime.responds(to: NSSelectorFromString("appLinkInitiatingOrigin"))' in w2
        assert "AppKit.Selector(TakeOver.self) { target in target.fire(nil) }" in w2
        assert "window.delegate?.windowDidBecomeKey(Notification(" in w2
        assert "menu.delegate?.menuNeedsUpdate(menu)" in w2
        assert "convenience init?(hexString" not in w2 and "init?(hexString: String)" in w2
        assert "convenience init(flag: Bool)" in w2


if __name__ == "__main__":
    main()
