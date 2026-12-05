import AppKit
import Dispatch
import Foundation
import SwiftUI
import WinSDK

@MainActor
final class HostingChecks: NSApplicationDelegate {
    private let app = NSApplication.shared
    private let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private var resets = 0
    private var replacementResets = 0
    private var results: [String] = []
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
        finish()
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
