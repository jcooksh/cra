#if os(Windows)
import Foundation
import WinSDK

public enum CraDownloadState: Int32, Sendable {
    case inProgress, complete, cancelled, interrupted
}

public enum CraDownloadControl: Int, Sendable {
    case pause, resume, cancel
}

@MainActor
public final class CraDownloadInfo {
    public var identifier: UInt32 = 0
    public var state: CraDownloadState = .inProgress
    public var paused = false
    public var isIncognito = false
    public var profileFolder: String?
    public var url = ""
    public var fullPath = ""
    public var suggestedName = ""
    public var receivedBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var percent = -1

    public init() {}
}

@MainActor
struct NativeHostedDownloads {
    typealias Observer = @convention(c) (
        UInt, UInt32, Int32, Int32, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int64, Int64, Int32
    ) -> Void
    typealias Watch = @convention(c) (OpaquePointer?, UInt, Observer?) -> Int32
    typealias Unwatch = @convention(c) (UInt) -> Void
    typealias Control = @convention(c) (UInt32, Int32) -> Int32
    typealias Stop = @convention(c) () -> Void

    private let watch: Watch
    let unwatch: Unwatch
    let control: Control
    let stop: Stop

    init?(module: HMODULE) {
        guard let watch = GetProcAddress(module, "CraWatchHostedDownloads"),
              let unwatch = GetProcAddress(module, "CraUnwatchHostedDownloads"),
              let control = GetProcAddress(module, "CraControlHostedDownload"),
              let stop = GetProcAddress(module, "CraStopHostedDownloads") else { return nil }
        self.watch = unsafeBitCast(watch, to: Watch.self)
        self.unwatch = unsafeBitCast(unwatch, to: Unwatch.self)
        self.control = unsafeBitCast(control, to: Control.self)
        self.stop = unsafeBitCast(stop, to: Stop.self)
    }

    func watch(_ page: OpaquePointer, token: UInt) {
        _ = watch(page, token, Self.observer)
    }

    static var withoutPage: ((CraDownloadInfo) -> Void)?

    private static let observer: Observer = { token, id, state, paused, incognito, profile, url, path, name, received, total, percent in
        guard let state = CraDownloadState(rawValue: state), let url, let path, let name else { return }
        let snapshot = (profile: profile.map { String(cString: $0) },
                        url: String(cString: url), path: String(cString: path), name: String(cString: name))
        DispatchQueue.main.async {
            guard !NativeHostedPages.stopping else { return }
            let download = CraDownloadInfo()
            download.identifier = id
            download.state = state
            download.paused = paused != 0
            download.isIncognito = incognito != 0
            download.profileFolder = snapshot.profile
            download.url = snapshot.url
            download.fullPath = snapshot.path
            download.suggestedName = snapshot.name
            download.receivedBytes = received
            download.totalBytes = total
            download.percent = Int(percent)
            if let browser = NativeHostedPages.running[token], let delegate = browser.delegate,
               browser.isIncognito == download.isIncognito {
                delegate.browser(browser, didUpdateDownload: download)
            } else {
                withoutPage?(download)
            }
        }
    }
}

extension CraCEFRuntime {
    public static func setHostedDownloadWithoutPage(_ handler: @escaping (CraDownloadInfo) -> Void) {
        NativeHostedDownloads.withoutPage = handler
    }

    public static func controlDownload(_ identifier: UInt32, action: CraDownloadControl) -> Bool {
        guard !NativeHostedPages.stopping, let api = NativeHostedPages.api else { return false }
        return api.downloads.control(identifier, Int32(action.rawValue)) != 0
    }
}
#endif
