import CraUpdateHost
import Dispatch
import Foundation

private struct SignedCraFeed {
    private struct Envelope: Decodable {
        let payload: Data
        let signature: Data
    }

    private struct Payload: Decodable {
        let channel: String
        let feed: Feed
    }

    private struct Feed: Codable {
        let assets: [Asset]

        enum CodingKeys: String, CodingKey { case assets = "Assets" }
    }

    private struct Asset: Codable {
        let packageID: String
        let version: String
        let type: String
        let fileName: String
        let sha1: String?
        let sha256: String
        let size: UInt64
        let notesMarkdown: String?
        let notesHTML: String?

        enum CodingKeys: String, CodingKey {
            case packageID = "PackageId"
            case version = "Version"
            case type = "Type"
            case fileName = "FileName"
            case sha1 = "SHA1"
            case sha256 = "SHA256"
            case size = "Size"
            case notesMarkdown = "NotesMarkdown"
            case notesHTML = "NotesHtml"
        }

        func isValid(expectedPackageID: String) -> Bool {
            type == "Full" && packageID.caseInsensitiveCompare(expectedPackageID) == .orderedSame &&
                !version.isEmpty && size > 0 && size <= UInt64(Int64.max) &&
                fileName.utf8.count <= 240 &&
                fileName.range(of: #"\A[A-Za-z0-9._-]+\.nupkg\z"#, options: .regularExpression) != nil &&
                sha256.range(of: #"\A[0-9A-Fa-f]{64}\z"#, options: .regularExpression) != nil
        }
    }

    let channel: String
    let packageID: String
    let publicKey: Data

    func decode(_ bytes: UnsafePointer<UInt8>, count: Int) -> UnsafeMutablePointer<CChar>? {
        let decoder = JSONDecoder()
        guard count > 0,
              let envelope = try? decoder.decode(Envelope.self, from: Data(bytes: bytes, count: count)),
              verifies(envelope),
              let payload = try? decoder.decode(Payload.self, from: envelope.payload),
              payload.channel == channel,
              payload.feed.assets.allSatisfy({ $0.isValid(expectedPackageID: packageID) }),
              let json = try? JSONEncoder().encode(payload.feed) else { return nil }

        return json.withUnsafeBytes { buffer in
            CraUpdateCopyFeed(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
    }

    private func verifies(_ envelope: Envelope) -> Bool {
        publicKey.withUnsafeBytes { key in
            envelope.payload.withUnsafeBytes { payload in
                envelope.signature.withUnsafeBytes { signature in
                    CraUpdateVerifySignature(
                        key.bindMemory(to: UInt8.self).baseAddress, key.count,
                        payload.bindMemory(to: UInt8.self).baseAddress, payload.count,
                        signature.bindMemory(to: UInt8.self).baseAddress, signature.count)
                }
            }
        }
    }
}

enum CraWindowsUpdates {
    private static let service = UpdateService()

    // Velopack install and uninstall hooks run before WinUI or any browser profile is opened.
    static func initialize() { CraUpdateInitialize() }

    // Status is emitted on the update worker. WinUI callers enqueue UI changes via DispatcherQueue.
    static func start(report: @escaping (String) -> Void) { service.start(report: report) }

    static func check() { service.check(interactively: true) }

    static func applyPendingOnExit() { service.applyPendingOnExit() }
}

private final class UpdateService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.cra.windows.updates", qos: .utility)
    private let lock = NSLock()
    private var manager: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var report: ((String) -> Void)?
    private var stopped = false
    private var feed: SignedCraFeed?

    func start(report: @escaping (String) -> Void) {
        queue.async { [self] in
            lock.lock()
            defer { lock.unlock() }
            guard !stopped, timer == nil else { return }
            self.report = report
            configure()
            guard manager != nil else { return }

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .seconds(4 * 60 * 60), leeway: .seconds(60))
            timer.setEventHandler { [weak self] in self?.checkNow(interactively: false) }
            self.timer = timer
            timer.activate()
        }
    }

    func check(interactively: Bool) {
        queue.async { [self] in checkNow(interactively: interactively) }
    }

    func applyPendingOnExit() {
        // Closing the browser does not wait for an in-progress HTTP download.
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        timer?.cancel()
        timer = nil
        if let manager, !CraUpdateApplyOnExit(manager) {
            logNativeError(manager)
        }
        // The native manager holds the verified package handle until this process exits.
    }

    private func configure() {
        let config = CraWindowsUpdateBuildConfiguration.self
        guard let publicKey = Data(base64Encoded: config.publicKey), !publicKey.isEmpty,
              let baseURL = URLComponents(string: config.baseURL),
              let host = baseURL.host?.lowercased(),
              baseURL.scheme == "https" || (baseURL.scheme == "http" &&
                  ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)),
              baseURL.user == nil, baseURL.password == nil, baseURL.query == nil,
              baseURL.fragment == nil,
              config.channel.range(of: #"\A[A-Za-z0-9._-]+\z"#, options: .regularExpression) != nil,
              !config.packageID.isEmpty else { return }

        feed = SignedCraFeed(channel: config.channel, packageID: config.packageID, publicKey: publicKey)
        manager = CraUpdateCreate(config.baseURL, config.packageID, config.channel, { context, bytes, count in
            guard let context, let bytes else { return nil }
            return Unmanaged<UpdateService>.fromOpaque(context).takeUnretainedValue()
                .feed?.decode(bytes, count: count)
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private func checkNow(interactively: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        guard let manager else {
            if interactively { report?("Install Cra using its setup file to receive updates.") }
            return
        }

        if interactively { report?("Checking for Cra updates…") }
        switch CraUpdateCheck(manager) {
        case 1:
            if let version = CraUpdatePendingVersion(manager) {
                report?("Cra \(String(cString: version)) will install when you close Cra.")
            }
        case 0:
            if interactively { report?("Cra is up to date.") }
        default:
            logNativeError(manager)
            if interactively { report?("Cra couldn’t check for or download an update.") }
        }
    }

    private func logNativeError(_ manager: OpaquePointer) {
        guard let error = CraUpdateLastError(manager), error.pointee != 0 else { return }
        let line = "Cra update: \(String(cString: error))\n"
        try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
    }
}
