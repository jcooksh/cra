import CraCEF
import Dispatch
#if os(macOS)
import Darwin
#endif
import Foundation

/// Runs the user's ABP rules in Chromium's own request pipeline. The signed bundle supplies
/// the extension code. The native host streams selected rule snapshots from the local data folder.
enum ChromiumFilterLists {
    static let extensionID = ChromiumFilterMessageHost.extensionID
    static let origin = ChromiumFilterMessageHost.origin
    static var directory: URL { AppPaths.supportDir.appendingPathComponent("NetworkFilters", isDirectory: true) }
    static var available = false // set once before Chromium starts

    #if os(macOS)
    static func install() throws -> String {
        let host = "dk.kildahl.cra.filters"
        let fm = FileManager.default
        let dir = directory
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("blocklist/chromium"),
              let executable = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: dir.appendingPathComponent("revision.json").path) { try publish([]) }
        let manifest: [String: Any] = ["name": host, "description": "Cra filter list updates", "path": executable.path,
                                       "type": "stdio", "allowed_origins": [origin]]
        let hosts = AppPaths.chromiumCache.appendingPathComponent("NativeMessagingHosts", isDirectory: true)
        try fm.createDirectory(at: hosts, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: manifest).write(to: hosts.appendingPathComponent(host + ".json"), options: .atomic)
        setenv("CRA_NETWORK_FILTER_DIR", dir.path, 1)
        available = true
        return source.path
    }

    /// The published framework can provision the startup profile through the installer.
    /// New frameworks set this choice during command-line installation for each profile.
    @MainActor static func finishStartupProfileInstall() {
        let marker = directory.appendingPathComponent("provisioned")
        guard available, !CraCEFRuntime.responds(to: NSSelectorFromString("setBundledNetworkRulesExpected:")),
              !CommandLine.arguments.contains("--force-enterprise-isolated-mode"),
              !FileManager.default.fileExists(atPath: marker.path),
              let source = Bundle.main.resourceURL?.appendingPathComponent("blocklist/chromium") else { return }
        Task {
            for _ in 0..<25 {
                let state = try? Data(contentsOf: AppPaths.chromiumCache.appendingPathComponent("Local State"))
                let local = state.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let name = (local?["profile"] as? [String: Any])?["last_used"] as? String ?? "Default"
                let path = name == "Default" ? nil : AppPaths.chromiumCache.appendingPathComponent(name).path
                if let json = CraCEFRuntime.extensionSettings(forProfile: path),
                   let records = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                   let entry = records[extensionID] as? [String: Any] {
                    guard entry["incognito"] == nil, entry["isolated_mode"] == nil,
                          CraCEFRuntime.preference("enterprise.isolated_mode", forProfile: path) != "1",
                          let params = try? JSONSerialization.data(withJSONObject: [
                            "path": source.path, "enableInIncognito": true
                          ]) else { return }
                    CraCEFRuntime.sendBrowserDevToolsMethod("Extensions.loadUnpacked", params: String(decoding: params, as: UTF8.self)) { result, error in
                        if error == nil, result?.contains(extensionID) == true {
                            try? Data().write(to: marker, options: .atomic)
                        }
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
    }

    #endif

    private struct Snapshot: Encodable {
        let revision: String
        let rules: [DesktopNetworkRules.Rule]
        let siteExceptions: [DesktopNetworkRules.Rule]
    }

    /// Publish the notification last, so readers always have a complete replacement.
    @discardableResult
    static func publish(_ rules: [DesktopNetworkRules.Rule], siteExceptions: [DesktopNetworkRules.Rule] = []) throws -> String {
        let revision = UUID().uuidString
        let encoder = JSONEncoder()
        let snapshot = try encoder.encode(Snapshot(revision: revision, rules: rules, siteExceptions: siteExceptions))
        #if os(Windows)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try encoder.encode(["revision": revision]).write(to: directory.appendingPathComponent("revision.json"), options: .atomic)
        let accepted = onBrowserUI {
            if rules.isEmpty { return CraCEFRuntime.deactivateHostedFilter() }
            return CraCEFRuntime.publishHostedFilter(revision: revision, rules: snapshot)
        }
        guard accepted else { throw CocoaError(.featureUnsupported) }
        #else
        try snapshot.write(to: directory.appendingPathComponent("rules.json"), options: .atomic)
        try encoder.encode(["revision": revision]).write(to: directory.appendingPathComponent("revision.json"), options: .atomic)
        expectNetworkRules(!rules.isEmpty)
        #endif
        return revision
    }

    /// Frameworks that provision the helper per profile also wait for its first
    /// ruleset before navigating in a new profile. The setter is thread-safe.
    static func expectNetworkRules(_ expected: Bool) {
        #if os(Windows)
        if !expected { onBrowserUI { _ = CraCEFRuntime.deactivateHostedFilter() } }
        #else
        let selector = NSSelectorFromString("setBundledNetworkRulesExpected:")
        if CraCEFRuntime.responds(to: selector) {
            CraCEFRuntime.setBundledNetworkRulesExpected(expected)
        }
        #endif
    }

    static func isCurrent(_ revision: String) -> Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("revision.json")) else { return false }
        return (try? JSONDecoder().decode([String: String].self, from: data))?["revision"] == revision
    }

    #if os(Windows)
    enum Acknowledgement {
        case pending, applied, failed
    }

    @MainActor static func acknowledgement(for revision: String) -> Acknowledgement {
        switch CraCEFRuntime.inspectHostedFilter(revision: revision) {
        case .pending:
            return .pending
        case .failed:
            return .failed
        case .staged(let directories):
            var allApplied = true
            for directory in directories {
                if (try? String(contentsOf: directory.appendingPathComponent("failed"), encoding: .utf8)) == revision {
                    return .failed
                }
                if (try? String(contentsOf: directory.appendingPathComponent("applied"), encoding: .utf8)) != revision {
                    allApplied = false
                }
            }
            return allApplied ? .applied : .pending
        }
    }

    private static func onBrowserUI<Result: Sendable>(_ work: @MainActor () -> Result) -> Result {
        if Thread.isMainThread { return MainActor.assumeIsolated { work() } }
        return DispatchQueue.main.sync { work() }
    }
    #else
    /// Chromium launches a separate copy of the app on macOS for this port.
    static func watch() -> Never {
        guard let path = ProcessInfo.processInfo.environment["CRA_NETWORK_FILTER_DIR"] else { exit(1) }
        ChromiumFilterMessageHost.watch(directory: URL(fileURLWithPath: path, isDirectory: true))
    }
    #endif
}
