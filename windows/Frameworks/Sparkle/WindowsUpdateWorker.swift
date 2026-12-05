import CraUpdateHost
import Dispatch
import Foundation

struct WindowsUpdateOffer: Sendable {
    let item: SUAppcastItem
    let bytes: UInt64
    let alreadyStaged: Bool
}

enum WindowsUpdateResult: Sendable {
    case none
    case found(WindowsUpdateOffer)
    case failed(String)
}

protocol WindowsUpdateWorking: Sendable {
    var installedVersion: String? { get }
    func discover() async -> WindowsUpdateResult
    func stage(progress: @escaping @Sendable (UInt64) -> Void) async -> String?
    func discard() async
    @MainActor func applyOnExit(relaunch: Bool) -> Bool
}

extension WindowsUpdateWorking {
    var installedVersion: String? { nil }
}

final class WindowsUpdateWorker: WindowsUpdateWorking, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.cra.windows.sparkle", qos: .utility)
    private let lock = NSLock()
    private let feed: SignedCraFeed
    private var manager: OpaquePointer?
    private(set) var installedVersion: String?

    init?() {
        let config = WindowsUpdateBuildConfiguration.self
        guard let key = Data(base64Encoded: config.publicKey), !key.isEmpty,
              let url = URLComponents(string: config.baseURL), url.host?.isEmpty == false, url.scheme == "https",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              config.packageID.range(of: #"\A[A-Za-z0-9.]+\z"#, options: .regularExpression) != nil,
              config.channel.range(of: #"\A[A-Za-z0-9._-]+\z"#, options: .regularExpression) != nil else { return nil }

        feed = SignedCraFeed(channel: config.channel, packageID: config.packageID, publicKey: key)
        guard let opened = CraUpdateCreate(config.baseURL, config.packageID, config.channel, { context, bytes, count in
            guard let context, let bytes else { return nil }
            return Unmanaged<WindowsUpdateWorker>.fromOpaque(context).takeUnretainedValue()
                .feed.decode(bytes, count: count)
        }, Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        guard let version = CraUpdateInstalledVersion(opened),
              let installed = String(validatingCString: version) else {
            CraUpdateDestroy(opened)
            return nil
        }
        manager = opened
        installedVersion = installed
    }

    deinit { if let manager { CraUpdateDestroy(manager) } }

    func discover() async -> WindowsUpdateResult {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                lock.lock()
                defer { lock.unlock() }
                guard let manager else { continuation.resume(returning: .failed("Windows updater unavailable.")); return }
                switch CraUpdateDiscover(manager) {
                case 0:
                    continuation.resume(returning: .none)
                case 1:
                    if let version = CraUpdateOfferedVersion(manager) {
                        let item = SUAppcastItem(version: String(cString: version),
                            notesHTML: CraUpdateOfferedNotes(manager).map { String(cString: $0) })
                        continuation.resume(returning: .found(.init(item: item,
                            bytes: CraUpdateOfferedSize(manager), alreadyStaged: false)))
                    } else {
                        continuation.resume(returning: .failed("The signed update has no version."))
                    }
                case 2:
                    if let version = CraUpdatePendingVersion(manager) {
                        let item = SUAppcastItem(version: String(cString: version), notesHTML: nil)
                        continuation.resume(returning: .found(.init(item: item, bytes: 0, alreadyStaged: true)))
                    } else {
                        continuation.resume(returning: .failed("The staged update has no version."))
                    }
                default:
                    continuation.resume(returning: .failed(error(manager)))
                }
            }
        }
    }

    func stage(progress: @escaping @Sendable (UInt64) -> Void) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                lock.lock()
                defer { lock.unlock() }
                guard let manager else { continuation.resume(returning: "Windows updater unavailable."); return }
                let receiver = UpdateProgressReceiver(report: progress)
                let staged = withExtendedLifetime(receiver) {
                    CraUpdateStage(manager, { context, byteCount in
                        guard let context else { return }
                        Unmanaged<UpdateProgressReceiver>.fromOpaque(context).takeUnretainedValue().report(byteCount)
                    }, Unmanaged.passUnretained(receiver).toOpaque())
                }
                continuation.resume(returning: staged ? nil : error(manager))
            }
        }
    }

    func applyOnExit(relaunch: Bool) -> Bool {
        guard lock.try() else { return false }
        defer { lock.unlock() }
        guard let manager else { return false }
        return CraUpdateApplyOnExit(manager, relaunch)
    }

    func discard() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                lock.lock()
                defer { lock.unlock() }
                if let manager { CraUpdateDiscard(manager) }
                continuation.resume()
            }
        }
    }

    private func error(_ manager: OpaquePointer) -> String {
        guard let pointer = CraUpdateLastError(manager), pointer.pointee != 0 else {
            return "Cra could not check for or stage the signed update."
        }
        return String(cString: pointer)
    }
}

private final class UpdateProgressReceiver {
    let report: @Sendable (UInt64) -> Void
    init(report: @escaping @Sendable (UInt64) -> Void) { self.report = report }
}
