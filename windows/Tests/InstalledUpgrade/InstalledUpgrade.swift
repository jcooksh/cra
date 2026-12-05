import AppKit
import CraCEF
import Foundation
import Sparkle

@MainActor
final class InstalledUpgrade {
    private struct Plan: Decodable {
        let versionA: String
        let versionB: String
        let url: URL
    }

    let root: URL
    let version: String
    let url: URL
    let isReplacement: Bool
    private var app: AppDelegate?
    private let retainedState = RetainedState()

    init?(shared: URL, urls: [URL], arguments: [String]) {
        guard let data = try? Data(contentsOf: shared.appendingPathComponent("upgrade-plan.json")),
              let plan = try? JSONDecoder().decode(Plan.self, from: data),
              plan.url.scheme == "http", plan.url.host == "127.0.0.1", plan.url.port != nil, plan.url.path == "/first",
              let executable = Bundle.main.executableURL,
              let manifest = try? String(contentsOf: executable.deletingLastPathComponent().appendingPathComponent("sq.version"), encoding: .utf8)
        else { return nil }
        let replacement = manifest.contains("<version>\(plan.versionB)</version>")
        let initial = manifest.contains("<version>\(plan.versionA)</version>")
        guard initial != replacement else { return nil }
        if replacement {
            guard FileManager.default.fileExists(atPath: shared.appendingPathComponent("initial/VeloQueueAccepted").path) else { return nil }
        } else {
            guard urls == [plan.url], arguments.dropFirst().map({ $0 }) == [plan.url.absoluteString] else { return nil }
        }
        version = replacement ? plan.versionB : plan.versionA
        root = shared.appendingPathComponent(replacement ? "replacement" : "initial", isDirectory: true)
        url = plan.url
        isReplacement = replacement
    }

    func initialize(quit: @escaping () -> Void, fail: @escaping (String) -> Void) {
        SPUWindowsLifecycle.initialize { [weak self] in
            guard self?.app?.isUpdateRelaunching == true else { return fail("The update did not use the original AppDelegate relaunch preparation") }
            quit()
        }
    }

    func activate(note: @escaping (String) -> Void, quit: @escaping () -> Void, fail: @escaping (String) -> Void) {
        if isReplacement {
            guard CraCEFRuntime.preference(SpellCheck.pref, forProfile: nil) == "false" else {
                return fail("The restarted version did not preserve the prior Chromium profile preference")
            }
        } else {
            guard CraCEFRuntime.setPreference(SpellCheck.pref, json: "false", forProfile: nil) else {
                return fail("The original version could not seed the isolated Chromium preference")
            }
        }
        if isReplacement {
            guard retainedState.verify(startURL: url) else {
                return fail("The automatically replaced version did not restore Cra's saved spaces, tabs, window or settings")
            }
            note("PASS Replacement restored Cra tabs, ordered spaces, window and selection IDs, settings, and incognito exclusion")
        }
        let app = AppDelegate { [weak self] in
            guard let self, !self.isReplacement, let settings = self.app?.store.settings else { return }
            self.retainedState.save(startURL: self.url, settings: settings)
            guard self.retainedState.verify(startURL: self.url) else {
                return fail("The original AppDelegate could not persist the test profile before update relaunch")
            }
            note("PASS Original AppDelegate persisted Cra tabs, spaces, window and settings before signed update")
        }
        self.app = app
        if !isReplacement { app.store.settings = RetainedState.settings }
        let updater = SoftwareUpdater.shared
        if isReplacement {
            let automatic = UserDefaults.standard.bool(forKey: "automaticUpdateWillRelaunchApp")
            let target = UserDefaults.standard.string(forKey: "updateSummaryPendingBuild") ?? "missing"
            note("Replacement restart defaults before updater start: automatic=\(automatic), version=\(target)")
        }
        updater.start(app: app)
        guard updater.isAvailable else { return fail("The original SoftwareUpdater could not start on installed version \(version)") }
        if isReplacement {
            guard updater.launchedByAutoUpdate, updater.updatedTo == version else {
                return fail("The original SoftwareUpdater read restart state automatic=\(updater.launchedByAutoUpdate), updatedTo=\(updater.updatedTo ?? "missing"), expected=\(version)")
            }
            note("PASS Automatically relaunched Velopack version \(version) preserved Chromium profile and Swift updater state")
            quit()
        } else {
            note("PASS Installed version \(version) started the original automatic SoftwareUpdater")
        }
    }

    func complete(note: (String) -> Void) -> Bool {
        guard SPUWindowsLifecycle.applyApprovedUpdateBeforeTermination() else { return false }
        if !isReplacement {
            guard app?.isUpdateRelaunching == true else { return false }
            let automatic = UserDefaults.standard.bool(forKey: "automaticUpdateWillRelaunchApp")
            let target = UserDefaults.standard.string(forKey: "updateSummaryPendingBuild") ?? "missing"
            note("Initial restart defaults before exit: automatic=\(automatic), version=\(target)")
            do {
                try version.write(to: root.appendingPathComponent("VeloQueueAccepted"), atomically: true, encoding: .utf8)
            } catch { return false }
            note("PASS Real Velopack queued the verified update after Chromium shut down")
        }
        return true
    }
}
