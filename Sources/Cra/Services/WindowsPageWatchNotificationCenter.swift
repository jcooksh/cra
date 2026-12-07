#if os(Windows)
import CryptoKit
import Foundation
import WinHost

/// Windows delivers toast clicks through COM, including clicks that launch Cra.
@MainActor
final class SystemPageWatchNotificationCenter: PageWatchNotificationCenter {
    private static weak var active: SystemPageWatchNotificationCenter?
    var opened: ([String: String]) -> Void = { _ in }
    var appIsActive: () -> Bool = { false }

    static func make() -> SystemPageWatchNotificationCenter? {
        if let active { return active }
        let result = WindowsNotificationIdentity.withInstalledIdentity { executable, id, clsid in
            "Cra".withCString(encodedAs: UTF16.self) { name in
                CraNotificationsStart(executable, id, clsid, name) { argument in
                    guard let argument else { return }
                    let data = Data(String(decodingCString: argument, as: UTF16.self).utf8)
                    guard let info = try? JSONDecoder().decode([String: String].self, from: data) else { return }
                    Task { @MainActor in SystemPageWatchNotificationCenter.active?.opened(info) }
                }
            }
        }
        guard let result, result >= 0 else {
            if let result { CraLog.note("Notify Me: Windows notification registration failed (\(result))") }
            return nil
        }
        let center = SystemPageWatchNotificationCenter()
        active = center
        return center
    }

    static func stop() {
        guard active != nil else { return }
        CraNotificationsStop()
        active = nil
    }

    func permission() async -> PageWatchNotificationPermission {
        let setting = CraNotificationsSetting()
        // Before the first genuine notification Windows may have no setting for this app ID.
        if UInt32(bitPattern: setting) == 0x80070490 { return .notAsked } // HRESULT_FROM_WIN32(ERROR_NOT_FOUND)
        return setting == 0 ? .allowed : .denied
    }

    func requestPermission() async -> PageWatchNotificationPermission {
        // Windows controls desktop toast permission in Settings and exposes its current value.
        await permission()
    }

    func post(identifier: String, title: String, body: String, userInfo: [String: String]) {
        guard let data = try? JSONEncoder().encode(userInfo) else { return }
        let payload = String(decoding: data, as: UTF8.self)
        // Shell tags are limited to 64 UTF-16 units. Equal request IDs replace the same notification.
        let tag = Data(SHA256.hash(data: Data(identifier.utf8))).base64EncodedString()
        let group = userInfo[PageWatchNotifier.watchKey] ?? "page-watch"
        let quiet = appIsActive()
        let result = tag.withCString(encodedAs: UTF16.self) { tag in
            group.withCString(encodedAs: UTF16.self) { group in
                title.withCString(encodedAs: UTF16.self) { title in
                    body.withCString(encodedAs: UTF16.self) { body in
                        payload.withCString(encodedAs: UTF16.self) { CraNotificationsShow(tag, group, title, body, $0, quiet) }
                    }
                }
            }
        }
        if result < 0 { CraLog.note("Notify Me: Windows notification delivery failed (\(result))") }
    }
}
#endif
