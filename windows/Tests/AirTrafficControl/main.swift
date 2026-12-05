import AppKit
import CraCore
import Foundation
import MenuInteractionSupport
import Observation
import SwiftUI
import WinSDK

// Only the app store boundary is supplied by the fixture. The settings models,
// Links button, sheet, route editor, menu policy, and mutations are production source.
@MainActor @Observable
final class SidebarStore {
    var settings = AppSettings()

    init() {
        settings.linkRoutes = []
        settings.defaultLinkDestination = .mostRecentSpace
    }

    let orderedSpaces = [
        Space(id: Foundation.UUID(), title: "Home", emoji: "", theme: .init(colors: [], intensity: 0, noise: 0, appearance: "light"),
              favoritesContainerID: Foundation.UUID(), pinnedContainerID: Foundation.UUID(),
              todayContainerID: Foundation.UUID(), createdAt: Date())
    ]
}

@MainActor
final class AirTrafficChecks: NSApplicationDelegate {
    private let store = SidebarStore()
    private let settings = NSWindow(contentRect: .init(x: 120, y: 120, width: 700, height: 570),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private var results: [String] = []
    private var failures = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.contentViewController = NSHostingController(rootView: AirTrafficControlLinkButton().environment(store))
        settings.makeKeyAndOrderFront(nil)
        afterLayout { self.openOriginalSheet() }
    }

    private func afterLayout(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(220), execute: action)
    }

    private func expect(_ condition: Bool, _ message: String) {
        if !condition { failures += 1 }
        results.append((condition ? "PASS " : "FAIL ") + message)
    }

    private func views(_ root: NSView?) -> [NSView] {
        guard let root else { return [] }
        return [root] + root.subviews.flatMap(views)
    }

    private func button(_ title: String, in window: NSWindow) -> NSButton? {
        views(window.contentView).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    private func openOriginalSheet() {
        button("Air Traffic Control…", in: settings)?.performClick(nil)
        afterLayout { self.checkEmptySheet() }
    }

    private func checkEmptySheet() {
        guard let sheet = settings.attachedSheet else {
            expect(false, "original Links control opens the full Air Traffic Control sheet")
            finish()
            return
        }
        let hwnd = sheet.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        expect(hwnd != nil && GetForegroundWindow() == hwnd, "original Links control creates the foreground AppKit sheet")
        expect(views(sheet.contentView).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("Add a route") },
               "empty original Air Traffic Control renders its help overlay")
        button("New Route", in: sheet)?.performClick(nil)
        afterLayout { self.checkRoute(in: sheet) }
    }

    private func checkRoute(in sheet: NSWindow) {
        let fields = views(sheet.contentView).compactMap { $0 as? NSTextField }
        let editor = fields.first { $0.placeholderString == "crabrowser.app" }
        expect(store.settings.linkRoutes.count == 1 && editor?.currentEditor() != nil &&
               fields.contains { $0.stringValue == "URL" } && fields.contains { $0.stringValue == "Open in" },
               "original New Route creates a real model entry, labels and focused native editor")
        if let hwnd = GetFocus(), editor?.currentEditor() != nil {
            _ = SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(0x78), 1)
        }
        expect(store.settings.linkRoutes.first?.text == "x", "native Windows typing writes the original route text")
        verifyDestination(in: sheet)
        let remove = button("Remove", in: sheet)
        expect(remove?.image?.systemSymbolName == "minus.circle.fill", "original Remove mounts its native glyph button")
        remove?.performClick(nil)
        expect(store.settings.linkRoutes.isEmpty, "original Remove action deletes the actual route")
        button("Close", in: sheet)?.performClick(nil)
        afterLayout { self.checkDismissal() }
    }

    private func verifyDestination(in sheet: NSWindow) {
        guard let raw = sheet.nativeWindowHandle,
              let popup = views(sheet.contentView).compactMap({ $0 as? NSButton })
                  .last(where: { $0.title.hasPrefix("Most Recent Space") }) else {
            expect(false, "original default destination has its native picker")
            return
        }
        let anchor = popup.convert(NSPoint(x: popup.bounds.minX, y: popup.bounds.minY), to: nil)
        let scale = sheet.backingScaleFactor
        let x = Int32((anchor.x * scale).rounded())
        let y = Int32(((sheet.frame.height - anchor.y) * scale).rounded())
        guard testMenuBegin(raw, 2, -1, x, y) != 0 else {
            expect(false, "original destination popup has an owned foreground menu")
            return
        }
        popup.performClick(nil)
        let menu = testMenuEnd(raw)
        expect(menu.count == 5 && menu.sentInput == 1 && menu.destroyed == 1 &&
               store.settings.defaultLinkDestination == .space(store.orderedSpaces[0].id) &&
               store.settings.linkRoutes.first?.destination == .mostRecentSpace,
               "real destination selection updates the original default without changing its route")
    }

    private func checkDismissal() {
        expect(settings.attachedSheet == nil && settings.isVisible, "original glyph dismiss closes the sheet and restores Settings")
        button("Air Traffic Control…", in: settings)?.performClick(nil)
        afterLayout {
            self.expect(self.settings.attachedSheet != nil &&
                        self.store.settings.defaultLinkDestination == .space(self.store.orderedSpaces[0].id),
                        "original Links button can reopen its sheet without resetting the destination")
            self.settings.attachedSheet.flatMap { self.button("Close", in: $0) }?.performClick(nil)
            self.finish()
        }
    }

    private func finish() {
        settings.close()
        if failures == 0 { results.append("PASS framework integration finished") }
        let report = results.joined(separator: "\n") + "\n"
        print(report)
        let arguments = CommandLine.arguments
        if let result = arguments.firstIndex(of: "--result"), result + 1 < arguments.count {
            do { try report.write(toFile: arguments[result + 1], atomically: true, encoding: .utf8) }
            catch {
                print(error)
                exit(2)
            }
        }
        exit(failures == 0 ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = AirTrafficChecks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
