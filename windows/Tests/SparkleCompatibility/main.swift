import CraUpdateHost
import Foundation
@testable import Sparkle

private struct Envelope: Encodable {
    let payload: Data
    let signature: Data
}

@MainActor
private enum Receipt {
    static var lines: [String] = []
    static let destination = CommandLine.arguments.firstIndex(of: "--result").flatMap { index -> URL? in
        guard CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[index + 1])
    }

    static func record(_ line: String) {
        lines.append(line)
        print(line)
    }

    static func write() throws {
        if let destination {
            try (lines.joined(separator: "\n") + "\n").write(to: destination, atomically: true, encoding: .utf8)
        }
    }
}

@MainActor
private func require(_ condition: Bool, _ description: String) {
    guard condition else {
        Receipt.record("FAIL " + description)
        try? Receipt.write()
        exit(1)
    }
    Receipt.record("PASS " + description)
}

@MainActor
private final class Driver: SPUUserDriver, SPUUpdaterDelegate {
    var offer: SUAppcastItem?
    var ready: SUAppcastItem?
    var choose: ((SPUUserUpdateChoice) -> Void)?
    var install: (() -> Void)?
    var willInstall = false

    func feedURLString(for updater: SPUUpdater) -> String? { nil }
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool {
        ready = item
        install = immediateInstallationBlock
        return true
    }
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) { willInstall = true }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) { print("Unexpected updater error: \(error)") }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) { offer = appcastItem; choose = reply }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {}
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {}
    func showUpdateInFocus() {}
    func dismissUpdateInstallation() {}
}

/// The fixture uses the real package hash check. This worker records the quit
/// handoff instead of invoking an installer or creating installation state.
@MainActor
private final class FixtureWorker: WindowsUpdateWorking {
    let offer: WindowsUpdateOffer
    let path: URL
    let sha256: String
    var downloads = 0
    var approvedRelaunch: Bool?

    init(version: String, size: UInt64, path: URL, sha256: String) {
        offer = .init(item: .init(version: version, notesHTML: nil), bytes: size, alreadyStaged: false)
        self.path = path
        self.sha256 = sha256
    }

    func discover() async -> WindowsUpdateResult { .found(offer) }
    func stage(progress: @escaping @Sendable (UInt64) -> Void) async -> String? {
        downloads += 1
        guard verify() else { return "The package bytes did not match the signed offer." }
        progress(offer.bytes)
        return nil
    }
    func discard() async {}
    func applyOnExit(relaunch: Bool) -> Bool {
        approvedRelaunch = relaunch
        return true
    }

    func verify() -> Bool {
        guard let file = path.withUnsafeFileSystemRepresentation({ $0.map { String(cString: $0) } }) else { return false }
        return (Array(file.utf16) + [0]).withUnsafeBufferPointer {
            CraUpdateVerifyPackageFile($0.baseAddress, offer.bytes, sha256)
        }
    }
}

@main
private enum SparkleCompatibilityChecks {
    @MainActor
    static func main() async throws {
        let key = Data(base64Encoded: probePublicKey)!
        let bytes = Data(base64Encoded: probePayload)!
        let signature = Data(base64Encoded: probeSignature)!
        let envelope = try JSONEncoder().encode(Envelope(payload: bytes, signature: signature))
        let feed = SignedCraFeed(channel: "win-x64", packageID: "Framework.UpdateProbe", publicKey: key)
        let verified = feed.authenticatedJSON(envelope)
        require(verified != nil, "the Windows native P-256 verifier authenticated the signed update offer")
        let catalog = try JSONSerialization.jsonObject(with: verified!) as! [String: [[String: Any]]]
        let asset = catalog["Assets"]!.first!
        let version = asset["Version"] as! String
        require(UpdateNotice.current(ready: nil, found: version, dismissed: false) == .available(version: "1.2.3"),
                "original Cra update-notice policy consumes the authenticated version")
        var tampered = bytes
        tampered[tampered.startIndex] ^= 1
        let changed = try JSONEncoder().encode(Envelope(payload: tampered, signature: signature))
        require(feed.authenticatedJSON(changed) == nil, "the Windows native verifier rejected an altered payload")
        require(SignedCraFeed(channel: "win-arm64", packageID: "Framework.UpdateProbe", publicKey: key)
            .authenticatedJSON(envelope) == nil, "the adapter rejected a signed feed for another channel")
        require(SignedCraFeed(channel: "win-x64", packageID: "Another.Package", publicKey: key)
            .authenticatedJSON(envelope) == nil, "the adapter rejected a signed feed for another product")

        let tag = "WindowsSparkleChecks-\(UUID().uuidString)"
        let package = FileManager.default.temporaryDirectory.appendingPathComponent(tag)
        let data = Data(probePackageText.utf8)
        try data.write(to: package)
        defer { try? FileManager.default.removeItem(at: package) }
        let worker = FixtureWorker(version: version, size: (asset["Size"] as! NSNumber).uint64Value,
                                   path: package, sha256: asset["SHA256"] as! String)
        require(worker.verify(), "the Windows package verifier accepted the signed size and SHA-256")
        var corrupted = data
        corrupted[corrupted.startIndex] ^= 1
        try corrupted.write(to: package)
        require(!worker.verify(), "the Windows package verifier refused same-length altered bytes")
        try data.write(to: package)

        var quitRequested = false
        SPUWindowsLifecycle.initialize { quitRequested = true }
        let preferences = UserDefaults(suiteName: tag)!
        defer { preferences.removePersistentDomain(forName: tag) }
        let driver = Driver()
        let updater = SPUUpdater(hostBundle: .main, userDriver: driver, delegate: driver,
                                 preferences: preferences, makeWorker: { worker })
        updater.automaticallyDownloadsUpdates = false
        try updater.start()
        await wait { driver.choose != nil }
        require(driver.offer?.versionString == version && worker.downloads == 0,
                "disabling automatic downloads leaves a verified offer without staging")
        driver.choose?(.install)
        await wait { driver.ready != nil }
        require(worker.downloads == 1 && driver.ready?.versionString == version,
                "consent stages the verified fixture and invokes the original updater delegate boundary")
        require(UpdateNotice.current(ready: driver.ready?.versionString, found: driver.offer?.versionString, dismissed: false)
            == .ready(version: version), "original Cra notice policy prefers the staged release")
        driver.install?()
        require(quitRequested && worker.approvedRelaunch == nil, "install requests quit before it queues a handoff")
        SPUWindowsLifecycle.applicationDeclinedUpdateRelaunch()
        require(SPUWindowsLifecycle.applyApprovedUpdateBeforeTermination() && worker.approvedRelaunch == false && driver.willInstall,
                "ordinary quit hands off an approved stage without relaunch after a cancelled restart")

        SPUWindowsLifecycle.updater = nil
        let automaticDriver = Driver()
        let automaticWorker = FixtureWorker(version: version, size: worker.offer.bytes, path: package, sha256: worker.sha256)
        let automaticUpdater = SPUUpdater(hostBundle: .main, userDriver: automaticDriver, delegate: automaticDriver,
                                          preferences: preferences, makeWorker: { automaticWorker })
        automaticUpdater.automaticallyDownloadsUpdates = true
        try automaticUpdater.start()
        await wait { automaticDriver.ready != nil }
        require(automaticDriver.offer == nil && automaticWorker.downloads == 1,
                "automatic checks stage the authenticated fixture without a user prompt")
        automaticDriver.install?()
        require(SPUWindowsLifecycle.applyApprovedUpdateBeforeTermination() && automaticWorker.approvedRelaunch == true,
                "approved quit preserves the requested relaunch at the fixture handoff")
        SPUWindowsLifecycle.updater = nil
        let manualDriver = Driver()
        let manualWorker = FixtureWorker(version: version, size: worker.offer.bytes, path: package, sha256: worker.sha256)
        let manualUpdater = SPUUpdater(hostBundle: .main, userDriver: manualDriver, delegate: manualDriver,
                                       preferences: preferences, makeWorker: { manualWorker })
        manualUpdater.automaticallyDownloadsUpdates = true
        try manualUpdater.start()
        await wait { manualDriver.ready != nil }
        require(!SPUWindowsLifecycle.hasQueuedInstaller && manualWorker.approvedRelaunch == nil,
                "staging an update alone has not started an installer")
        require(SPUWindowsLifecycle.applyApprovedUpdateBeforeTermination(relaunchIfInstalling: true)
                && SPUWindowsLifecycle.hasQueuedInstaller && manualWorker.approvedRelaunch == true,
                "a manual restart delegates its one relaunch to the approved staged installer")
        Receipt.record("PASS framework integration finished")
        try Receipt.write()
        if Receipt.destination != nil { try await Task.sleep(nanoseconds: 3_000_000_000) }
    }

    @MainActor
    private static func wait(_ finished: () -> Bool) async {
        for _ in 0..<250 {
            if finished() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        require(false, "Sparkle delegate callback did not arrive")
    }
}
