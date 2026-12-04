import CraCEF
import CraCefFixture
import Foundation

private struct CheckError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@main
struct CEFLinkSummaryChecks {
    @MainActor
    static func main() async {
        let args = CommandLine.arguments
        func argument(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }
        let receipt = argument("--result").map { URL(fileURLWithPath: $0) }
        let helper = argument("--cef-helper").map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: args[0]).deletingLastPathComponent().appendingPathComponent("cef/CraCefFetch.exe")
        var transcript: [String] = []
        func check(_ value: Bool, _ message: String) throws {
            guard value else { throw CheckError(message: message) }
            transcript.append("PASS " + message)
        }
        do {
            try await runInForeground(helper: helper, check: check)
            transcript.append("PASS isolated CEF URLRequest finished")
            transcript.append("PASS framework integration finished")
            try save(transcript, to: receipt)
        } catch {
            transcript.append("FAIL " + error.localizedDescription)
            try? save(transcript, to: receipt)
            exit(1)
        }
    }

    @MainActor
    private static func runInForeground(helper: URL, check: (Bool, String) throws -> Void) async throws {
        guard let window = craCefTestWindowStart() else { throw CheckError(message: "Couldn't open the CEF test window") }
        defer { craCefTestWindowStop(window) }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(12)
        var shownSince: ContinuousClock.Instant?
        while clock.now < deadline {
            if craCefTestWindowIsForeground(window) != 0 {
                if shownSince == nil { shownSince = clock.now }
                if let shownSince, clock.now - shownSince >= .seconds(3) { break }
            } else {
                shownSince = nil
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        try check(craCefTestWindowIsForeground(window) != 0 && shownSince.map { clock.now - $0 >= .seconds(3) } == true,
                  "CEF test window was maximized and foreground on the primary monitor")
        func requireForeground() throws {
            guard craCefTestWindowIsForeground(window) != 0 else {
                throw CheckError(message: "The CEF test window lost the foreground on the primary monitor")
            }
        }
        do {
            try await run(helper: helper) { value, message in
                try requireForeground()
                try check(value, message)
            }
            craCefTestWindowShowResult(window, 1)
            for _ in 0..<30 {
                try requireForeground()
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            craCefTestWindowShowResult(window, 0)
            try? await Task.sleep(for: .seconds(3))
            throw error
        }
    }

    @MainActor
    private static func run(helper: URL, check: (Bool, String) throws -> Void) async throws {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("Cra-CEF-test-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: scratch) }
        var port: UInt16 = 0
        guard let local = craCefFixtureStart(&port), port != 0 else { throw CheckError(message: "Couldn't start the owned loopback fixture") }
        defer { craCefFixtureStop(local) }
        CraCEFRuntime.configureIsolatedFetch(helper: helper, profile: scratch.appendingPathComponent("profile"), useLocalFixture: true)

        let scope = "http://cra-cef-fixture.test:\(port)"
        let redirect = scope + "/redirect"
        let raw: (Int, String, String) = await withCheckedContinuation { done in
            CraCEFRuntime.fetchPluginURL(redirect, headers: ["Accept": "text/html"], profilePath: nil) { status, url, _, body in
                done.resume(returning: (status, url, body))
            }
        }
        try check(CraCEFRuntime.testedEngineVersion == "156.0.8078.96", "live request used exact CEF Chromium 156.0.8078.96")
        try check(raw.0 == 302 && raw.1 == scope + "/page" && raw.2.isEmpty && craCefFixtureCount(local, 1) == 0,
                  "CEF stopped at the redirect and reported its relative target without requesting it")

        let service = LinkSummaryFetch()
        func request(_ address: String) -> LinkSummaryRequest {
            LinkSummaryRequest(link: URL(string: address)!, profilePath: nil, httpsOnly: false, searchQuery: nil, language: "en")
        }
        let page = await service.load(request(redirect))
        try check(page?.url.absoluteString == scope + "/page" && page?.html.contains("cef-real-engine-receipt") == true
                    && craCefFixtureCount(local, 0) == 2 && craCefFixtureCount(local, 1) == 1,
                  "unchanged LinkSummaryFetch asked CEF for both allowed HTTP hops and returned the HTML")
        let denied = await service.load(request(scope + "/forbidden"))
        try check(denied == nil && craCefFixtureCount(local, 2) == 1 && craCefFixtureCount(local, 3) == 0,
                  "unchanged origin policy refused the literal loopback redirect before a second request")
        let literal = await service.load(request("http://127.0.0.1:\(port)/blocked"))
        try check(literal == nil && craCefFixtureCount(local, 3) == 0,
                  "unchanged origin policy refused an initial literal loopback address")
    }

    private static func save(_ lines: [String], to receipt: URL?) throws {
        lines.forEach { print($0) }
        if let receipt {
            try (lines.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        }
    }
}
