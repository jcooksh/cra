import AppKit
import CraCore
import Foundation
import Observation
import SwiftUI
import WinSDK

// The original settings controls, sheets, and persisted model are exercised here.
// The browser's full sidebar is outside this host.
@MainActor @Observable
final class SidebarStore {
    private let file = JSONStore<AppSettings>("settings.json")
    var settings = AppSettings() { didSet { file.save(settings) } }
    let orderedSpaces: [Space] = []
    let profiles: [BrowserProfile] = []
    let defaultProfileName: String? = nil

    init() {
        settings.linkRoutes = []
        settings.openLinksInForeground = true
    }

    func savedSettings() -> AppSettings {
        file.flush()
        return file.load(or: { AppSettings() })
    }
}

enum ExtensionStore {
    static func profilePath(_ folder: String) -> String? {
        folder == "Default" ? nil : AppPaths.chromiumCache.appendingPathComponent(folder).path
    }
}

// The app's registry uses this for matching key presses. This fixture reads the
// real registry's configured shortcut label and never performs key matching.
enum KeyboardLayoutCharacters {
    static func types(_ character: String) -> Bool { false }
}

@MainActor
private final class LinksChecks: NSApplicationDelegate {
    private let settings = SidebarStore()
    private let window = NSWindow(contentRect: .init(x: 120, y: 120, width: 684, height: 650),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private var lines: [String] = []
    private var observedTooltip: HWND? = nil
    private var previousPointer: POINT? = nil
    private var accessibilityClient: Process?

    private var hwnd: HWND? { window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.contentViewController = NSHostingController(rootView: LinksPane().environment(settings))
        let accessibility = CommandLine.arguments.contains("--accessibility")
        if accessibility { window.title = "Cra Links accessibility fixture" }
        window.makeKeyAndOrderFront(nil)
        later(.milliseconds(500)) {
            if accessibility { self.testAccessibility() }
            else { self.testHelp() }
        }
    }

    private func later(_ delay: DispatchTimeInterval = .milliseconds(200), _ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
    }

    private func assert(_ result: Bool, _ message: String) {
        lines.append((result ? "PASS " : "FAIL ") + message)
    }

    private func views(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { views($0) }
    }

    private func button(_ title: String, in target: NSWindow) -> NSButton? {
        views(target.contentView).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    private func point(of view: NSView, in target: NSWindow) -> POINT {
        let rect = view.convert(view.visibleRect, to: nil)
        let scale = target.backingScaleFactor
        return POINT(x: Int32((rect.midX * scale).rounded()),
                     y: Int32(((target.frame.height - rect.midY) * scale).rounded()))
    }

    private func click(_ view: NSButton?, in target: NSWindow) {
        guard let view, let owner = target.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              owner == GetForegroundWindow() else { return }
        _ = view.scrollToVisible(view.bounds)
        target.contentView?.layoutSubtreeIfNeeded()
        guard !view.visibleRect.isEmpty else { return }
        let point = point(of: view, in: target)
        let position = LPARAM(UInt32(UInt16(truncatingIfNeeded: point.x)) |
                              UInt32(UInt16(truncatingIfNeeded: point.y)) << 16)
        _ = SendMessageW(owner, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), position)
        _ = SendMessageW(owner, UINT(WM_LBUTTONUP), 0, position)
    }

    private func testAccessibility() {
        let client = Process()
        client.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("CraLinksAccessibilityClient.exe")
        client.arguments = [String(GetCurrentProcessId())]
        let report = Pipe()
        client.standardOutput = report
        client.terminationHandler = { [weak self] child in
            let log = String(decoding: report.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Task { @MainActor in
                guard let self else { return }
                self.accessibilityClient = nil
                self.lines += log.split(separator: "\n").map(String.init)
                self.assert(child.terminationStatus == 0, "the separate Windows accessibility client exited successfully")
                self.assert(!self.settings.settings.openLinksInForeground && !self.settings.savedSettings().openLinksInForeground,
                            "assistive interaction updates and persists the original New tabs preference")
                self.assert(self.settings.settings.linkRoutes.count == 1 && self.window.attachedSheet == nil,
                            "assistive interaction creates a real route and dismisses its sheet")
                self.finish()
            }
        }
        do {
            accessibilityClient = client
            try client.run()
        } catch {
            assert(false, "could not launch the separate Windows accessibility client: \(error)")
            finish()
        }
    }

    private func testHelp() {
        let original = views(window.contentView)
        assert(original.compactMap { $0 as? NSScrollView }.first?.hasVerticalScroller == true,
               "original Links pane shows the requested native vertical scroll indicator")
        guard let hwnd, hwnd == GetForegroundWindow(),
              let help = original.first(where: { $0.toolTip?.contains("Send links from other apps") == true }) else {
            assert(false, "original route description is in the foreground and has help")
            testPreference()
            return
        }

        var previous = POINT()
        if GetCursorPos(&previous) { previousPointer = previous }
        _ = help.scrollToVisible(help.bounds)
        window.contentView?.layoutSubtreeIfNeeded()
        assert(!help.visibleRect.isEmpty, "the original route help is visible in the scrolling viewport")
        var screen = point(of: help, in: window)
        let hovering = ClientToScreen(hwnd, &screen) && WindowFromPoint(screen) == hwnd && SetCursorPos(screen.x, screen.y)
        assert(hovering, "the mouse enters the original route help in the native window")
        later(.milliseconds(800)) { self.checkHelp() }
    }

    private func checkHelp() {
        if let hwnd {
            var candidate = GetTopWindow(nil)
            while let tip = candidate {
                var name = [WCHAR](repeating: 0, count: 80)
                if GetWindow(tip, UINT(GW_OWNER)) == hwnd, IsWindowVisible(tip),
                   GetClassNameW(tip, &name, Int32(name.count)) > 0,
                   String(decodingCString: name, as: UTF16.self) == "tooltips_class32" {
                    observedTooltip = tip
                    break
                }
                candidate = GetWindow(tip, UINT(GW_HWNDNEXT))
            }
        }
        assert(observedTooltip != nil, "hovering the original route description opens a native tooltip owned by Settings")
        testPreference()
    }

    private func testPreference() {
        let preference = button("Switch to links opened in new tabs", in: window)
        click(preference, in: window)
        later {
            self.assert(self.observedTooltip.map { !IsWindow($0) } ?? false, "native help is dismissed on interaction")
            if let previous = self.previousPointer, self.hwnd == GetForegroundWindow() {
                _ = SetCursorPos(previous.x, previous.y)
            }
            self.assert(!self.settings.settings.openLinksInForeground && !self.settings.savedSettings().openLinksInForeground,
                        "the original checkbox updates and persists the real New tabs preference")
            self.click(self.button("Air Traffic Control…", in: self.window), in: self.window)
            self.later { self.testAirTrafficControl() }
        }
    }

    private func testAirTrafficControl() {
        if let sheet = window.attachedSheet {
            assert(button("New Route", in: sheet) != nil, "original Links row opens Air Traffic Control")
            click(button("New Route", in: sheet), in: sheet)
            later {
                self.assert(self.settings.settings.linkRoutes.count == 1, "original New Route creates an editable link rule")
                self.click(self.button("Close", in: sheet), in: sheet)
                self.later { self.testNotification() }
            }
        } else {
            assert(false, "original Links row opens Air Traffic Control")
            testNotification()
        }
    }

    private func testNotification() {
        assert(window.attachedSheet == nil, "dismissing Air Traffic restores the full Links pane")
        NotificationCenter.default.post(name: LinkHandlersView.show, object: nil)
        later {
            let sheet = self.window.attachedSheet
            let text = self.views(sheet?.contentView).compactMap { $0 as? NSTextField }
            self.assert(text.contains { $0.stringValue == "Websites that open links" },
                        "the production Websites notification reaches Links and opens its original sheet")
            if let sheet { self.click(self.button("Close", in: sheet), in: sheet) }
            self.later { self.finish() }
        }
    }

    private func finish() {
        window.close()
        let success = !lines.contains { $0.hasPrefix("FAIL") }
        if success { lines.append("PASS framework integration finished") }
        let report = lines.joined(separator: "\n") + "\n"
        print(report)
        writeResult(report)
        exit(success ? 0 : 1)
    }
}

private func writeResult(_ report: String) {
    if let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count {
        try? report.write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
    }
}

MainActor.assumeIsolated {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("CraLinksPane-\(Foundation.UUID())")
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    guard SetEnvironmentVariableW(Array("CRA_DATA_DIR".utf16) + [0], Array(root.path.utf16) + [0]),
          ProcessInfo.processInfo.environment["CRA_DATA_DIR"] == root.path,
          AppPaths.supportDir.path == DataFolderPath.resolved(root).path else {
        let failure = "FAIL Could not isolate the fixture settings directory\n"
        print(failure)
        writeResult(failure)
        exit(2)
    }
    let checks = LinksChecks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
