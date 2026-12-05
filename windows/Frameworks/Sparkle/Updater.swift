import CraUpdateHost
import Dispatch
import Foundation

public struct SUAppcastItem: Sendable {
    public let displayVersionString: String
    public let versionString: String
    public let itemDescription: String?

    init(version: String, notesHTML: String?) {
        displayVersionString = version
        versionString = version
        itemDescription = notesHTML
    }
}

public struct SPUUserUpdateState: Sendable {
    public enum Stage: Sendable { case notDownloaded, downloaded }
    public let userInitiated: Bool
    public let stage: Stage
}

public enum SPUUserUpdateChoice: Sendable { case install, dismiss, skip }
public struct SPUUpdatePermissionRequest: Sendable {}
public struct SUUpdatePermissionResponse: Sendable {
    public let automaticUpdateChecks: Bool
    public let sendSystemProfile: Bool

    public init(automaticUpdateChecks: Bool, sendSystemProfile: Bool) {
        self.automaticUpdateChecks = automaticUpdateChecks
        self.sendSystemProfile = sendSystemProfile
    }
}

public struct SPUDownloadData: Sendable { public let data: Data }

@MainActor
public protocol SPUUpdaterDelegate: AnyObject {
    func feedURLString(for updater: SPUUpdater) -> String?
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem)
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error)
}

@MainActor
public protocol SPUUserDriver: AnyObject {
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void)
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void)
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void)
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void)
    func showDownloadInitiated(cancellation: @escaping () -> Void)
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64)
    func showDownloadDidReceiveData(ofLength length: UInt64)
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void)
    func showUpdateInFocus()
    func dismissUpdateInstallation()
}

/// The Windows host calls these at process entry and after any quit blockers are resolved.
@MainActor
public enum SPUWindowsLifecycle {
    static var requestQuit: (() -> Void)?
    static var updater: SPUUpdater?
    private static var allowsUpdates = false

    public static var hasConfiguredFeed: Bool {
        allowsUpdates && !WindowsUpdateBuildConfiguration.baseURL.isEmpty &&
            !WindowsUpdateBuildConfiguration.packageID.isEmpty &&
            !WindowsUpdateBuildConfiguration.publicKey.isEmpty
    }

    public static func initialize(allowsUpdates: Bool = true, requestApplicationQuit: @escaping () -> Void) {
        guard requestQuit == nil else { return }
        CraUpdateInitialize()
        self.allowsUpdates = allowsUpdates
        requestQuit = requestApplicationQuit
    }

    @discardableResult
    public static func applyApprovedUpdateBeforeTermination(relaunchIfInstalling: Bool = false) -> Bool {
        updater?.applyOnExit(relaunchIfInstalling: relaunchIfInstalling) ?? true
    }

    public static var hasQueuedInstaller: Bool { updater?.queuedInstaller == true }

    public static func applicationDeclinedUpdateRelaunch() {
        updater?.cancelRelaunch()
    }
}

@MainActor
public final class SPUUpdater {
    private enum State { case idle, checking, offered, downloading, ready }

    private weak var userDriver: (any SPUUserDriver)?
    private weak var delegate: (any SPUUpdaterDelegate)?
    private let hostBundle: Bundle
    private let preferences: UserDefaults
    private let makeWorker: () -> (any WindowsUpdateWorking)?
    private var worker: (any WindowsUpdateWorking)?
    private var timer: DispatchSourceTimer?
    private var state = State.idle
    private var generation = 0
    private var readyItem: SUAppcastItem?
    private var approvedForQuit = false
    private var relaunch = false
    fileprivate private(set) var queuedInstaller = false
    public private(set) var lastUpdateCheckDate: Date?
    public var installedVersion: String? { worker?.installedVersion }

    public var automaticallyDownloadsUpdates: Bool {
        get { preferences.object(forKey: "SUAutomaticallyUpdate") as? Bool ?? true }
        set {
            let wasAutomatic = automaticallyDownloadsUpdates
            preferences.set(newValue, forKey: "SUAutomaticallyUpdate")
            if newValue && !wasAutomatic && state == .offered {
                state = .idle
                schedule(after: 0)
            }
        }
    }

    public var canCheckForUpdates: Bool {
        worker != nil && state != .checking && state != .downloading
    }

    public convenience init(hostBundle: Bundle, applicationBundle: Bundle,
                            userDriver: any SPUUserDriver, delegate: any SPUUpdaterDelegate) {
        self.init(hostBundle: hostBundle, userDriver: userDriver, delegate: delegate,
                  preferences: .standard, makeWorker: { WindowsUpdateWorker() })
    }

    init(hostBundle: Bundle, userDriver: any SPUUserDriver, delegate: any SPUUpdaterDelegate,
         preferences: UserDefaults, makeWorker: @escaping () -> (any WindowsUpdateWorking)?) {
        self.hostBundle = hostBundle
        self.userDriver = userDriver
        self.delegate = delegate
        self.preferences = preferences
        self.makeWorker = makeWorker
        lastUpdateCheckDate = preferences.object(forKey: "SULastCheckTime") as? Date
    }

    public func start() throws {
        guard worker == nil, SPUWindowsLifecycle.requestQuit != nil, SPUWindowsLifecycle.updater == nil,
              let worker = makeWorker() else {
            throw issue("Windows update support requires an installed build, a signed release channel, and the app lifecycle hooks.")
        }
        self.worker = worker
        SPUWindowsLifecycle.updater = self
        schedule(after: 0)
    }

    public func checkForUpdates() { check(interactively: true) }

    public func resetUpdateCycleAfterShortDelay() { schedule(after: 2) }

    private func schedule(after delay: TimeInterval) {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.check(interactively: false)
                let configured = self.hostBundle.object(forInfoDictionaryKey: "SUScheduledCheckInterval") as? NSNumber
                self.schedule(after: max(60, configured?.doubleValue ?? 8 * 60 * 60))
            }
        }
        self.timer = timer
        timer.activate()
    }

    private func check(interactively: Bool) {
        guard let worker, canCheckForUpdates else {
            if interactively { userDriver?.showUpdateInFocus() }
            return
        }
        if state == .ready {
            if interactively { showReady() }
            return
        }
        if state == .offered {
            if interactively { userDriver?.showUpdateInFocus() }
            return
        }
        state = .checking
        generation += 1
        let token = generation
        if interactively { userDriver?.showUserInitiatedUpdateCheck { [weak self] in self?.cancel() } }
        Task {
            let result = await worker.discover()
            lastUpdateCheckDate = Date()
            preferences.set(lastUpdateCheckDate, forKey: "SULastCheckTime")
            guard token == generation else {
                await worker.discard()
                state = .idle
                return
            }
            switch result {
            case .none:
                state = .idle
                if interactively { userDriver?.showUpdateNotFoundWithError(issue("Cra is up to date."), acknowledgement: {}) }
            case .failed(let message): fail(message, interactively: interactively)
            case .found(let offer):
                if offer.alreadyStaged {
                    didStage(offer.item, interactively: interactively)
                } else if !interactively && automaticallyDownloadsUpdates {
                    stage(offer, interactively: false)
                } else {
                    state = .offered
                    userDriver?.showUpdateFound(with: offer.item,
                        state: .init(userInitiated: interactively, stage: .notDownloaded)) { [weak self] choice in
                        guard let self, self.state == .offered, self.generation == token else { return }
                        if choice == .install { self.stage(offer, interactively: true) }
                        else { self.state = .idle }
                    }
                }
            }
        }
    }

    private func stage(_ offer: WindowsUpdateOffer, interactively: Bool) {
        guard let worker else { return }
        state = .downloading
        let token = generation
        if interactively {
            userDriver?.showDownloadInitiated { [weak self] in self?.cancel() }
            userDriver?.showDownloadDidReceiveExpectedContentLength(offer.bytes)
        }
        Task {
            let failure = await worker.stage { [weak self] bytes in
                guard interactively else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token, self.state == .downloading else { return }
                    self.userDriver?.showDownloadDidReceiveData(ofLength: bytes)
                }
            }
            guard token == generation else {
                await worker.discard()
                state = .idle
                return
            }
            if let failure { fail(failure, interactively: interactively) }
            else { didStage(offer.item, interactively: interactively) }
        }
    }

    private func didStage(_ item: SUAppcastItem, interactively: Bool) {
        state = .ready
        readyItem = item
        approvedForQuit = delegate?.updater(self, willInstallUpdateOnQuit: item, immediateInstallationBlock: {
            [weak self] in self?.installAndRelaunch()
        }) ?? true
        if interactively { showReady() }
    }

    private func showReady() {
        userDriver?.showReady(toInstallAndRelaunch: { [weak self] choice in
            if choice == .install { self?.installAndRelaunch() }
        })
    }

    private func installAndRelaunch() {
        guard state == .ready else { return }
        relaunch = true
        SPUWindowsLifecycle.requestQuit?()
    }

    fileprivate func applyOnExit(relaunchIfInstalling: Bool) -> Bool {
        if queuedInstaller { return true }
        guard let item = readyItem, state == .ready, approvedForQuit || relaunch else { return true }
        guard worker?.applyOnExit(relaunch: relaunch || relaunchIfInstalling) == true else {
            delegate?.updater(self, didAbortWithError: issue("Windows could not queue the verified update."))
            return false
        }
        queuedInstaller = true
        delegate?.updater(self, willInstallUpdate: item)
        return true
    }

    private func cancel() { generation += 1 }

    fileprivate func cancelRelaunch() { relaunch = false }

    private func fail(_ message: String, interactively: Bool) {
        state = .idle
        let error = issue(message)
        delegate?.updater(self, didAbortWithError: error)
        if interactively { userDriver?.showUpdaterError(error, acknowledgement: {}) }
    }

    private func issue(_ message: String) -> NSError {
        NSError(domain: "Cra.WindowsSparkle", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
