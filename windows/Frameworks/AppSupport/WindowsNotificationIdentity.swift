#if os(Windows)
import Foundation
import WinHost

/// The installed launcher and browser host use one identity across updates.
enum WindowsNotificationIdentity {
    static let appID = "Cra.Browser.PageWatch"
    static let activator = "{4B1BA648-F24B-4E64-8506-C0B79A50BC46}"

    static func withInstalledIdentity(_ action: (UnsafePointer<UInt16>, UnsafePointer<UInt16>, UnsafePointer<UInt16>) -> Int32) -> Int32? {
        guard let exe = WindowsLaunchAtLogin.processExecutable(),
              let launcher = WindowsLaunchAtLogin.installedLauncher(for: exe) else { return nil }
        var path = launcher.path.replacingOccurrences(of: "/", with: "\\")
        if path.first == "\\", path.dropFirst(2).first == ":" { path.removeFirst() }
        return path.withCString(encodedAs: UTF16.self) { executable in
            appID.withCString(encodedAs: UTF16.self) { id in
                activator.withCString(encodedAs: UTF16.self) { clsid in action(executable, id, clsid) }
            }
        }
    }

    static func uninstall() {
        _ = withInstalledIdentity { CraNotificationsUninstall($0, $1, $2) }
    }
}
#endif
