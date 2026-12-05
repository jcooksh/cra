import AppKit
import CraCEF
import Foundation

@MainActor
final class HostedExtensionSettingsProof {
    private let name = "Cra Extension Settings Fixture"
    private let folderName = "extension-settings-proof"
    private var changes = 0

    func prepare(in root: URL) throws {
        let folder = root.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let manifest = """
            {"name":"\(name)","version":"1.0","manifest_version":3,
             "content_scripts":[{"matches":["http://127.0.0.1/extension-settings-probe*"],
                                 "js":["marker.js"],"run_at":"document_end"}]}
            """
        try manifest.write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try #"document.title += " [enabled]";"#.write(
            to: folder.appendingPathComponent("marker.js"), atomically: true, encoding: .utf8)
        CraCEFRuntime.setExtensionPaths([folder.path], profiles: "Default|Profile 1")
        CraCEFRuntime.setExtensionSettingsChangeHandler { [weak self] in self?.changes += 1 }
    }

    func run(defaultPage: CraBrowser, first: URL, note: (String) -> Void) async -> String? {
        defer { CraCEFRuntime.setExtensionSettingsChangeHandler(nil) }
        let root = DataFolderPath.craChromiumDirectory
        let named = root.appendingPathComponent("Profile 1", isDirectory: true).path
        let missing = root.appendingPathComponent("Profile 999", isDirectory: true).path
        guard await wait({ self.fixture(nil) != nil && self.fixture(named) != nil }),
              let id = fixture(nil)?.key, fixture(named)?.key == id,
              CraCEFRuntime.extensionSettings(forProfile: missing) == nil,
              !CraCEFRuntime.setExtensionEnabled(id, enabled: false, profilePath: missing),
              !CraCEFRuntime.setExtensionEnabled("bad-id", enabled: true, profilePath: nil) else {
            return "Live extension settings did not resolve the exact loaded profiles"
        }

        let checkURL = first.deletingLastPathComponent().appendingPathComponent("extension-settings-probe").absoluteString
        let defaultURL = checkURL + "?default"
        let namedPage = CraBrowser(frame: .zero, url: checkURL + "?named-start", delegate: nil,
                                   incognito: false, profilePath: named)
        defer { namedPage.close() }
        defaultPage.loadURL(defaultURL)
        let enabledTitle = "Cra extension settings fixture [enabled]"
        guard await wait({ namedPage.currentTitle == enabledTitle && defaultPage.currentTitle == enabledTitle }) else {
            return "The fixture extension did not run in both loaded profiles"
        }

        let beforeDisable = changes
        guard CraCEFRuntime.setExtensionEnabled(id, enabled: false, profilePath: named),
              await wait({ self.changes > beforeDisable && self.userDisabled(in: named) }),
              !userDisabled(in: nil) else {
            return "The late profile did not report its live local disable"
        }

        namedPage.loadURL(checkURL + "?named-disabled")
        defaultPage.loadURL(checkURL + "?default-still-enabled")
        guard await wait({ !namedPage.isLoading && namedPage.currentTitle == "Cra extension settings fixture"
                            && defaultPage.currentURL.hasSuffix("?default-still-enabled")
                            && defaultPage.currentTitle == enabledTitle }) else {
            return "Chromium applied the disable outside the named profile or kept the disabled content script"
        }

        let beforeEnable = changes
        guard CraCEFRuntime.setExtensionEnabled(id, enabled: true, profilePath: named),
              await wait({ self.changes > beforeEnable && !self.userDisabled(in: named) }) else {
            return "Chromium did not report the user re-enable in the live preference"
        }
        namedPage.loadURL(checkURL + "?named-reenabled")
        guard await wait({ namedPage.currentTitle == enabledTitle }) else {
            return "The re-enabled extension did not run on a fresh document"
        }
        guard !CraCEFRuntime.uninstallExtension(id, profilePath: missing),
              !CraCEFRuntime.uninstallExtension("invalid", profilePath: named) else {
            return "Removing an extension accepted a missing profile or invalid ID"
        }
        let beforeRemoval = changes
        guard CraCEFRuntime.uninstallExtension(id, profilePath: named),
              await wait({ self.changes > beforeRemoval && self.fixture(named) == nil }),
              fixture(nil)?.key == id,
              !namedPage.uninstallExtension(id) else {
            return "Native removal failed in the requested profile or accepted an already removed ID"
        }
        namedPage.loadURL(checkURL + "?named-removed")
        defaultPage.loadURL(checkURL + "?default-after-remove")
        guard await wait({ namedPage.currentURL.hasSuffix("?named-removed") && !namedPage.isLoading
                            && namedPage.currentTitle == "Cra extension settings fixture"
                            && defaultPage.currentURL.hasSuffix("?default-after-remove")
                            && defaultPage.currentTitle == enabledTitle }) else {
            return "The removed content script survived or the other profile lost its own extension"
        }

        note("PASS The original extension settings API observed live switch changes in the late profile, restored its content script, and removed it only from the requested profile")
        return nil
    }

    private func fixture(_ profile: String?) -> (key: String, value: [String: Any])? {
        guard let result = CraCEFRuntime.extensionSettings(forProfile: profile),
              let settings = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: [String: Any]] else {
            return nil
        }
        return settings.first { _, value in
            (value["manifest"] as? [String: Any])?["name"] as? String == name ||
            (value["path"] as? String)?.hasSuffix(folderName) == true
        }
    }

    private func userDisabled(in profile: String?) -> Bool {
        guard let entry = fixture(profile)?.value else { return false }
        if let reasons = entry["disable_reasons"] as? [Int] { return reasons.contains(1) }
        return (entry["state"] as? Int) == 0
    }

    private func wait(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<140 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}
