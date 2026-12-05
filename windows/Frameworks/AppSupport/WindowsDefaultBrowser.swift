#if os(Windows)
import Foundation
import WinHost

struct WindowsDefaultBrowser {
    struct Status {
        let isCra: Bool
        let handler: URL?
        let name: String?
    }

    private let launcherPath: String?

    static var installed: Self {
        let launcher = WindowsLaunchAtLogin.processExecutable().flatMap(WindowsLaunchAtLogin.installedLauncher(for:))
        return Self(launcherPath: launcher.map { nativePath($0.path) })
    }

    var status: Status {
        let secure = Self.association(https: true)
        let unencrypted = Self.association(https: false)
        let isCra = matchesLauncher(secure) && matchesLauncher(unencrypted)
        let other = matchesLauncher(secure) ? unencrypted : secure ?? unencrypted
        let name = other.flatMap { _ in
            Self.association(https: secure != nil && !matchesLauncher(secure), friendlyName: true)
        }
        return Status(isCra: isCra, handler: isCra ? nil : other.map { URL(fileURLWithPath: $0) }, name: isCra ? nil : name)
    }

    func openSettings() throws {
        guard let launcherPath else { throw RegistrationError.installRequired }
        let result = launcherPath.withCString(encodedAs: UTF16.self) { craRegisterDefaultBrowserCandidate($0) }
        guard result == 0 else { throw RegistrationError.registration(result) }
        guard craOpenDefaultBrowserSettings() != 0 else { throw RegistrationError.settingsUnavailable }
    }

    private func matchesLauncher(_ association: String?) -> Bool {
        guard let launcherPath, let association else { return false }
        return launcherPath.compare(Self.nativePath(association), options: [.caseInsensitive, .literal],
                                    locale: Locale(identifier: "en_US_POSIX")) == .orderedSame
    }

    private static func association(https: Bool, friendlyName: Bool = false) -> String? {
        var value = [UInt16](repeating: 0, count: 32768)
        let capacity = UInt32(value.count)
        guard craReadWebAssociation(https ? 1 : 0, friendlyName ? 1 : 0, &value, capacity) != 0,
              value[0] != 0 else { return nil }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF16.self)
    }

    private static func nativePath(_ path: String) -> String {
        var native = path.replacingOccurrences(of: "/", with: "\\")
        if native.first == "\\", native.dropFirst().dropFirst().first == ":" { native.removeFirst() }
        return native
    }

    private enum RegistrationError: LocalizedError {
        case installRequired, registration(Int32), settingsUnavailable

        var errorDescription: String? {
            switch self {
            case .installRequired: return "Install Cra to make it your default browser."
            case .registration(let code): return "Windows couldn’t register Cra as a browser (error \(code))."
            case .settingsUnavailable: return "Windows couldn’t open Default Apps."
            }
        }
    }
}
#endif
