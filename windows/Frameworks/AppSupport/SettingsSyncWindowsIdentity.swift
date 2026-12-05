#if os(Windows)
import CraSyncIdentity
import Foundation

enum SettingsSyncWindowsIdentity {
    static func seed() -> String? {
        var system = [UInt8](repeating: 0, count: 256)
        var user = [UInt8](repeating: 0, count: 68)
        let systemLength = craReadSyncSystemID(&system, system.count)
        let userLength = craReadSyncUserSID(&user, user.count)
        guard systemLength > 0, userLength > 0 else { return nil }
        return seed(system: Data(system.prefix(systemLength)), user: Data(user.prefix(userLength)))
    }

    static func seed(system: Data, user: Data) -> String? {
        guard !system.isEmpty, !user.isEmpty else { return nil }
        return "cra-sync:windows:\(system.base64EncodedString()):user-\(user.base64EncodedString())"
    }
}
#endif
