#if os(Windows)
import Foundation
import WinSDK

struct WindowsLaunchAtLogin {
    private static let runKey = #"Software\Microsoft\Windows\CurrentVersion\Run"#
    private static let value = "Cra"
    private static let commandLimit = 260

    private let command: String?
    private let registrySubkey: String

    static let installed = Self(hostExecutable: processExecutable(), registrySubkey: runKey)

    init(hostExecutable: URL?, registrySubkey: String) {
        command = hostExecutable.flatMap(Self.installedCommand)
        self.registrySubkey = registrySubkey
    }

    var isInstalled: Bool { command != nil }

    var isEnabled: Bool {
        guard let command, let current = try? registeredCommand() else { return false }
        return Self.sameCommand(current, command)
    }

    func setEnabled(_ enabled: Bool) throws {
        guard let command else { throw RegistrationError.installRequired }
        let current = try registeredCommand()
        if let current, !Self.sameCommand(current, command) {
            throw RegistrationError.differentRegistration
        }
        guard enabled != (current != nil) else { return }

        let status = registrySubkey.withCString(encodedAs: UTF16.self) { key in
            Self.value.withCString(encodedAs: UTF16.self) { value in
                if enabled {
                    return command.withCString(encodedAs: UTF16.self) { data in
                        RegSetKeyValueW(HKEY_CURRENT_USER, key, value, REG_SZ, data,
                                        DWORD((command.utf16.count + 1) * MemoryLayout<WCHAR>.size))
                    }
                }
                return RegDeleteKeyValueW(HKEY_CURRENT_USER, key, value)
            }
        }
        guard status == ERROR_SUCCESS || (!enabled && status == ERROR_FILE_NOT_FOUND) else {
            throw RegistrationError.registry(status)
        }
        guard isEnabled == enabled else { throw RegistrationError.changeNotApplied }
    }

    private func registeredCommand() throws -> String? {
        var data = [WCHAR](repeating: 0, count: Self.commandLimit + 1)
        var bytes = DWORD(data.count * MemoryLayout<WCHAR>.size)
        let status = registrySubkey.withCString(encodedAs: UTF16.self) { key in
            Self.value.withCString(encodedAs: UTF16.self) { value in
                RegGetValueW(HKEY_CURRENT_USER, key, value, DWORD(RRF_RT_REG_SZ), nil, &data, &bytes)
            }
        }
        if status == ERROR_FILE_NOT_FOUND || status == ERROR_PATH_NOT_FOUND { return nil }
        guard status == ERROR_SUCCESS else { throw RegistrationError.registry(status) }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF16.self)
    }

    private static func sameCommand(_ first: String, _ second: String) -> Bool {
        first.compare(second, options: [.caseInsensitive, .literal], locale: Locale(identifier: "en_US_POSIX")) == .orderedSame
    }

    static func processExecutable() -> URL? {
        var path = [WCHAR](repeating: 0, count: 32768)
        let length = Int(GetModuleFileNameW(nil, &path, DWORD(path.count)))
        guard length > 0, length < path.count else { return nil }
        return URL(fileURLWithPath: String(decoding: path.prefix(length), as: UTF16.self))
    }

    static func installedLauncher(for host: URL) -> URL? {
        let directory = host.deletingLastPathComponent()
        let root = directory.deletingLastPathComponent()
        let launcher = directory.appendingPathComponent("Cra.exe")
        guard host.isFileURL, ["crahost.exe", "cra.exe"].contains(host.lastPathComponent.lowercased()),
              directory.lastPathComponent.lowercased() == "current",
              isFile(root.appendingPathComponent("Update.exe")),
              isFile(directory.appendingPathComponent("sq.version")),
              !FileManager.default.fileExists(atPath: root.appendingPathComponent(".portable").path),
              isFile(host), isFile(launcher) else { return nil }
        return launcher
    }

    private static func installedCommand(host: URL) -> String? {
        guard let launcher = installedLauncher(for: host) else { return nil }
        let path = launcher.path.replacingOccurrences(of: "/", with: "\\")
        let command = "\"\(path)\""
        guard !path.contains("\""), !path.utf16.contains(0), command.utf16.count <= commandLimit else { return nil }
        return command
    }

    private static func isFile(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private enum RegistrationError: LocalizedError {
        case installRequired, differentRegistration, changeNotApplied
        case registry(LSTATUS)

        var errorDescription: String? {
            switch self {
            case .installRequired: return "Install Cra to launch it when you sign in."
            case .differentRegistration: return "A different Cra installation is already set to start when you sign in."
            case .changeNotApplied: return "Windows didn’t apply the change to Cra’s startup registration."
            case .registry(let status): return "Windows couldn’t change Cra’s startup registration (error \(status))."
            }
        }
    }
}
#endif
