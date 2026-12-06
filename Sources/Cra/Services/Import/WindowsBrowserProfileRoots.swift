#if os(Windows)
import AppKit
import Foundation

/// Resolve the default profile locations without opening a browser profile.
struct WindowsBrowserProfileRoots {
    let local: URL
    let roaming: URL

    static let current = {
        let appData = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("AppData", isDirectory: true)
        return Self(local: NSWorkspace.windowsAppDataDirectory(roaming: false) ?? appData.appendingPathComponent("Local", isDirectory: true),
                    roaming: NSWorkspace.windowsAppDataDirectory(roaming: true) ?? appData.appendingPathComponent("Roaming", isDirectory: true))
    }()

    func dataDirectory(for id: String) -> URL? {
        switch id {
        case "chrome": return chromium("Google/Chrome")
        case "brave": return chromium("BraveSoftware/Brave-Browser")
        case "edge": return chromium("Microsoft/Edge")
        case "vivaldi": return chromium("Vivaldi")
        case "chromium": return chromium("Chromium")
        case "helium": return chromium("imput/Helium")
        case "opera": return roaming.appendingPathComponent("Opera Software/Opera Stable", isDirectory: true)
        case "operagx": return roaming.appendingPathComponent("Opera Software/Opera GX Stable", isDirectory: true)
        case "firefox":
            let standard = roaming.appendingPathComponent("Mozilla/Firefox", isDirectory: true)
            return existingDirectory(standard) ? standard :
                packagedDirectory(prefix: "Mozilla.Firefox_", path: "LocalCache/Roaming/Mozilla/Firefox") ?? standard
        case "zen": return roaming.appendingPathComponent("zen", isDirectory: true)
        default: return nil
        }
    }

    func browserCompanySupport(_ name: String) -> URL {
        let standard = local.appendingPathComponent(name, isDirectory: true)
        return existingDirectory(standard) ? standard :
            packagedDirectory(prefix: "TheBrowserCompany.\(name)_", path: "LocalCache/Local/\(name)") ?? standard
    }

    private func chromium(_ vendorPath: String) -> URL {
        local.appendingPathComponent(vendorPath + "/User Data", isDirectory: true)
    }

    private func packagedDirectory(prefix: String, path: String) -> URL? {
        let packages = local.appendingPathComponent("Packages", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: packages.path)) ?? []
        return entries.sorted().lazy.filter { $0.lowercased().hasPrefix(prefix.lowercased()) }
            .map { packages.appendingPathComponent($0, isDirectory: true).appendingPathComponent(path, isDirectory: true) }
            .first(where: existingDirectory)
    }

    private func existingDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
#endif
