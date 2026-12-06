import AppKit
import Foundation
import WinSDK
import ucrt

@MainActor
final class DownloadActionsProof: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 540, height: 340),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let history = DownloadHistory.shared
    private let files = FileManager.default
    private let receipt: URL
    private var results: [String] = []

    init(receipt: URL) { self.receipt = receipt }

    func applicationDidFinishLaunching(_ notification: Notification) {
        check(PlatformWindow(window: window).open(title: "Cra verifies Download History", maximized: true),
              "open the native verification window")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { self.run() }
    }

    private func run() {
        let handle = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        check(handle != nil && GetForegroundWindow() == handle && IsZoomed(handle) &&
              MonitorFromWindow(handle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
              MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              "verification is maximized on the primary monitor")
        let sample = AppPaths.supportDir.appendingPathComponent("Cra Windows proof-é." + Foundation.UUID().uuidString + ".txt")
        let survivor = AppPaths.supportDir.appendingPathComponent("not-removable.txt")
        let content = Data("Cra test fixture only".utf8)
        do {
            try content.write(to: sample)
            let zone = "[ZoneTransfer]\r\nZoneId=3\r\nReferrerUrl=https://referrer.invalid/page\r\n" +
                       "HostUrl=https://source.invalid/test?key=one=two\r\n"
            try Data(zone.utf8).write(to: URL(fileURLWithPath: sample.path + ":Zone.Identifier"))
        } catch {
            check(false, "write isolated fixture and Zone.Identifier: \(error)")
            finish()
            return
        }
        check(history.whereFroms(for: sample.path) == ["https://source.invalid/test?key=one=two", "https://referrer.invalid/page"],
              "original row reads Chromium's source and referrer from the actual Windows file")
        let visible = history.add(path: sample.path)
        let missing = history.add(path: survivor.path)
        history.moveToTrash(missing)
        history.moveToTrash(visible)
        waitForRecycle(sample: sample, removed: visible.id, retained: missing.id, attempts: 32)
    }

    private func waitForRecycle(sample: URL, removed: Foundation.UUID, retained: Foundation.UUID, attempts: Int) {
        if history.entries.contains(where: { $0.id == removed }), attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
                self.waitForRecycle(sample: sample, removed: removed, retained: retained, attempts: attempts - 1)
            }
            return
        }
        check(!files.fileExists(atPath: sample.path) && !history.entries.contains(where: { $0.id == removed }),
              "the original Move to Trash removes its row after the shell confirms recycling")
        check(history.entries.contains(where: { $0.id == retained }),
              "a failed recycle keeps the original history row")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600)) {
            let saved = JSONStore<[DownloadHistory.Entry]>("downloads.json").load(or: { [] })
            self.check(saved.map(\.id) == [retained], "the original downloads store persisted the successful operation only")
            self.finish()
        }
    }

    private func check(_ value: Bool, _ name: String) { results.append((value ? "PASS " : "FAIL ") + name) }

    private func finish() {
        let passed = results.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { results.append("PASS framework integration finished") }
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(passed ? 0 : 1)
    }
}

guard let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count else { exit(2) }
let receipt = URL(fileURLWithPath: CommandLine.arguments[index + 1])
let sandbox = receipt.deletingLastPathComponent().appendingPathComponent(Foundation.UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: false)
let configured = "CRA_DATA_DIR".withCString(encodedAs: UTF16.self) { key in
    sandbox.path.withCString(encodedAs: UTF16.self) { value in
        _wputenv_s(key, value) == 0 && SetEnvironmentVariableW(key, value)
    }
}
guard configured, AppPaths.supportDir.lastPathComponent == sandbox.lastPathComponent else { exit(2) }

MainActor.assumeIsolated {
    let delegate = DownloadActionsProof(receipt: receipt)
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
}
