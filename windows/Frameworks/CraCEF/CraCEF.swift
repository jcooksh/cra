import Foundation

/// Windows bridge for the original engine entry points.
@preconcurrency @MainActor
public enum CraCEFRuntime {
    private static var session: IsolatedCEF?
    public private(set) static var testedEngineVersion: String?

    public static func configureIsolatedFetch(helper: URL, profile: URL, useLocalFixture: Bool = false) {
        session = IsolatedCEF(helper: helper, profile: profile, useLocalFixture: useLocalFixture)
        testedEngineVersion = nil
    }

    public static func fetchURL(_ url: String, headers: [String: String]?, profilePath: String?,
                                completion: @escaping (Int, String, String, String) -> Void) {
        _ = NativeHostedPluginFetch.start(url: url, headers: headers, profilePath: profilePath,
                                         mode: .preview, completion: completion)
    }

    public static func fetchPluginURL(_ url: String, headers: [String: String]?, profilePath: String?,
                                      completion: @escaping (Int, String, String, String) -> Void) {
        _ = startPluginURLFetch(url, headers: headers, profilePath: profilePath, completion: completion)
    }

    public static func startPluginURLFetch(_ url: String, headers: [String: String]?, profilePath: String?,
                                           completion: @escaping (Int, String, String, String) -> Void) -> (@MainActor () -> Void) {
        if CraWindowsBrowserHost.chromeModule != nil {
            return NativeHostedPluginFetch.start(url: url, headers: headers, profilePath: profilePath, completion: completion)
        }
        // The separately configured CEF fetch is for the isolated probe.
        guard let session, session.owns(profilePath) else {
            completion(0, url, "", "")
            return {}
        }
        let task = Task { @MainActor in
            let reply = try? await session.fetch(url: url, headers: headers ?? [:])
            guard !Task.isCancelled else { return }
            guard let reply else {
                completion(0, url, "", "")
                return
            }
            testedEngineVersion = reply.engine
            let base = URL(string: reply.url.isEmpty ? url : reply.url)
            let resolved = reply.location.isEmpty ? nil : URL(string: reply.location, relativeTo: base)?.absoluteURL
            completion(reply.status, resolved?.absoluteString ?? base?.absoluteString ?? url, reply.mime, reply.body)
        }
        return { task.cancel() }
    }
}

private actor IsolatedCEF {
    private struct Query: Encodable {
        let url: String
        let headers: [String: String]
    }

    struct Reply: Decodable, Sendable {
        let status: Int
        let url: String
        let location: String
        let mime: String
        let body: String
        let engine: String
    }

    private let helper: URL
    private let profile: URL
    private let useLocalFixture: Bool

    init(helper: URL, profile: URL, useLocalFixture: Bool) {
        self.helper = helper
        self.profile = profile.standardizedFileURL
        self.useLocalFixture = useLocalFixture
    }

    nonisolated func owns(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else { return true }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL == profile
    }

    /// Each request runs to completion before the next request can open the same
    /// profile. CEF itself reads and writes the profile in the sandboxed helper.
    func fetch(url: String, headers: [String: String]) throws -> Reply {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("CraCefFetch-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: profile, withIntermediateDirectories: true)
        let request = work.appendingPathComponent("request.json")
        let response = work.appendingPathComponent("response.json")
        try JSONEncoder().encode(Query(url: url, headers: headers)).write(to: request, options: .atomic)

        let process = Process()
        process.executableURL = helper
        process.currentDirectoryURL = helper.deletingLastPathComponent()
        process.arguments = ["--cra-request=\(request.path)", "--cra-response=\(response.path)", "--cra-cache=\(profile.path)"]
        if useLocalFixture { process.arguments?.append("--cra-local-fixture") }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 22, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        let result = try JSONDecoder().decode(Reply.self, from: Data(contentsOf: response))
        guard result.engine == "156.0.8078.96" else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
}
