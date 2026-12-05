import AppKit
import Dispatch
import Foundation
import SwiftUI
import WinSDK

private struct AdvancedRows: View {
    let actions: AdvancedSettingsActions
    let updates: AdvancedUpdateCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            actions
            updates
        }
    }
}

@MainActor
final class HostingChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private var resets = 0
    private var replacementResets = 0
    private var results: [String] = []
    private var openedURLs: [String] = []
    private var exports = 0
    private var updateChecks = 0
    private lazy var controls = NSHostingController(rootView: ResetTranslatedSitesButton { [weak self] in
        self?.resets += 1
    })

    private var button: NSButton? { controls.view.subviews.first as? NSButton }
    private var handle: HWND? { window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) }

    private func check(_ passed: Bool, _ name: String) {
        results.append((passed ? "PASS " : "FAIL ") + name)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.contentViewController = controls
        check(PlatformWindow(window: window).open(title: "Cra Settings control hosting", maximized: true),
              "create original control's native host")
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { self.pressReset() }
    }

    private func click(_ view: NSView) {
        guard let handle else { return }
        let rect = view.convert(view.bounds, to: nil)
        let x = Int16(clamping: Int((rect.midX * window.backingScaleFactor).rounded()))
        let y = Int16(clamping: Int(((window.frame.height - rect.midY) * window.backingScaleFactor).rounded()))
        let position = LPARAM(UInt32(UInt16(bitPattern: x)) | (UInt32(UInt16(bitPattern: y)) << 16))
        _ = SendMessageW(handle, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), position)
        _ = SendMessageW(handle, UINT(WM_LBUTTONUP), 0, position)
    }

    private func pressReset() {
        check(handle != nil && GetForegroundWindow() == handle && IsZoomed(handle) &&
              MonitorFromWindow(handle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "test on the maximized primary interactive desktop")
        guard let button else {
            check(false, "render original Reset Translated-site Prompts")
            finish()
            return
        }
        check(window.contentView === controls.view && button.title == "Reset Translated-site Prompts" &&
              button.isEnabled && !button.frame.isEmpty && controls.preferredContentSize == button.fittingSize,
              "original Advanced settings button mounts with measured native layout")
        click(button)
        DispatchQueue.main.async {
            self.check(self.resets == 1 && self.button === button && button.title == "Done" && !button.isEnabled,
                       "native click calls the original action and updates the same button to disabled Done")
            self.click(button)
            self.check(self.resets == 1, "disabled native control rejects a second click")
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(2250)) { self.checkReset(button) }
        }
    }

    private func checkReset(_ button: NSButton) {
        check(button.title == "Reset Translated-site Prompts" && button.isEnabled,
              "the original timed state change restores the button")
        controls.rootView = ResetTranslatedSitesButton { [weak self] in self?.replacementResets += 1 }
        if let handle {
            _ = SendMessageW(handle, UINT(WM_KEYDOWN), WPARAM(VK_SPACE), 1 | (0x39 << 16))
            _ = SendMessageW(handle, UINT(WM_KEYUP), WPARAM(VK_SPACE), LPARAM(0xc0390001))
        }
        check(button === self.button && window.firstResponder === button && replacementResets == 1 && resets == 1,
              "real Windows Space activates the focused original control using its replacement root action")

        let mark = NSHostingController(rootView: BrandMark(size: 52))
        window.contentViewController = mark
        check(mark.view.subviews.first.flatMap { ($0 as? NSImageView)?.image?.sourceURL?.lastPathComponent } ==
                "cra-mark@2x.png" && mark.preferredContentSize == CGSize(width: 52, height: 52),
              "original settings BrandMark loads its bundled asset at its requested size")
        mark.rootView = BrandMark(size: 36, mono: true)
        check(mark.view.subviews.first.flatMap { ($0 as? NSImageView)?.image?.sourceURL?.lastPathComponent } ==
                "cra-mark-mono.png" && mark.preferredContentSize == CGSize(width: 36, height: 36),
              "changing the original BrandMark value updates its image and native layout")
        checkAdvancedRows()
    }

    private func advancedRows(available: Bool, summary: String) -> AdvancedRows {
        AdvancedRows(actions: AdvancedSettingsActions(openURL: { [weak self] in self?.openedURLs.append($0) },
                                                       resetTranslatedSitePrompts: { [weak self] in self?.resets += 1 },
                                                       exportData: { [weak self] in self?.exports += 1 }),
                     updates: AdvancedUpdateCheck(isAvailable: available, summary: summary,
                                                  checkForUpdates: { [weak self] in self?.updateChecks += 1 }))
    }

    private func checkAdvancedRows() {
        let controller = NSHostingController(rootView: advancedRows(available: true, summary: "Ready to check"))
        window.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        let buttons = controller.view.subviews.first?.subviews.first?.subviews.compactMap { $0 as? NSButton } ?? []
        guard let stack = controller.view.subviews.first,
              let actionRow = stack.subviews.first,
              let updateRow = stack.subviews.last,
              buttons.count == 3,
              let update = updateRow.subviews.first as? NSButton,
              let status = updateRow.subviews.last as? NSTextField else {
            check(false, "mount both original Advanced settings rows")
            finish()
            return
        }
        let more = buttons[0]
        let reset = buttons[1]
        let export = buttons[2]
        check(buttons.map(\.title) == ["More Settings…", "Reset Translated-site Prompts", "Export Data"] &&
              more.frame.minX == actionRow.bounds.minX && reset.frame.minX - more.frame.maxX == 16 &&
              export.frame.maxX == actionRow.bounds.maxX && export.frame.minX - reset.frame.maxX > 32 &&
              stack.bounds.maxY - actionRow.frame.maxY == 14,
              "original three-button row applies its spacing and top padding and keeps Export Data at the trailing edge")
        check(updateRow.frame.minX == actionRow.frame.minX && actionRow.frame.minY - updateRow.frame.maxY == 20 &&
              status.frame.minX - update.frame.maxX == 8 && status.frame.midY == update.frame.midY,
              "nested stacks apply horizontal, vertical, and leading alignment with the requested gaps")
        check(status.stringValue == "Ready to check" && status.textColor == .secondaryLabelColor &&
              status.frame.size == status.fittingSize,
              "original update status uses measured native text and the Windows secondary label color")
        if let handle {
            _ = UpdateWindow(handle)
            check(hasTextPixels(status, in: handle), "paint the original update-status text on the native window")
        }
        click(more)
        click(export)
        click(update)
        check(openedURLs == ["chrome://settings"] && exports == 1 && updateChecks == 1,
              "clicks reach each original row's separate product action")
        click(reset)
        DispatchQueue.main.async {
            controller.view.layoutSubtreeIfNeeded()
            self.check(self.resets == 2 && reset.title == "Done" && !reset.isEnabled &&
                       actionRow.subviews.contains { $0 === reset } && export.frame.maxX == actionRow.bounds.maxX,
                       "nested observed state updates the same Reset button and retains trailing export alignment")
            controller.rootView = self.advancedRows(available: false, summary: "Last checked")
            controller.view.layoutSubtreeIfNeeded()
            self.click(update)
            self.check(updateRow.subviews.first === update && !update.isEnabled && self.updateChecks == 1 &&
                       updateRow.subviews.last === status && status.stringValue == "Last checked",
                       "changed update state reuses native controls and prevents disabled activation")
            self.finish()
        }
    }

    private func hasTextPixels(_ field: NSTextField, in handle: HWND) -> Bool {
        guard let dc = GetDC(handle) else { return false }
        defer { _ = ReleaseDC(handle, dc) }
        let rect = field.convert(field.bounds, to: nil)
        let scale = window.backingScaleFactor
        let x = Int32((rect.minX * scale).rounded(.up))
        let y = Int32(((window.frame.height - rect.maxY) * scale).rounded(.up))
        let width = Int32((rect.width * scale).rounded(.down))
        let height = Int32((rect.height * scale).rounded(.down))
        guard width > 1, height > 1 else { return false }
        let background = GetPixel(dc, x, y)
        for row in 1..<height {
            for column in 1..<width {
                if GetPixel(dc, x + column, y + row) != background { return true }
            }
        }
        return false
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
    let checks = HostingChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
