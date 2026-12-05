import CraUpdateHost
import Foundation
import WinSDK
import ucrt

@main
struct WindowsLauncher {
    static func main() {
        // Velopack handles its maintenance invocations before Cra opens any profile data.
        CraUpdateInitialize()
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first?.hasPrefix("--veloapp-") == true { return }
        do {
            try launch(arguments: arguments)
        } catch {
            let message = Array(error.localizedDescription.utf16) + [0]
            let title = Array("Cra could not start".utf16) + [0]
            _ = message.withUnsafeBufferPointer { body in
                title.withUnsafeBufferPointer { caption in
                    MessageBoxW(nil, body.baseAddress, caption.baseAddress, UINT(MB_OK | MB_ICONERROR))
                }
            }
            exit(EXIT_FAILURE)
        }
    }

    private static func launch(arguments: [String]) throws {
        let files = FileManager.default
        let profile = DataFolderPath.craChromiumDirectory
        try files.createDirectory(at: profile, withIntermediateDirectories: true)
        guard let profilePath = realpath(profile.path, nil) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: profile.path])
        }
        defer { free(profilePath) }

        var module = [WCHAR](repeating: 0, count: 32768)
        let length = GetModuleFileNameW(nil, &module, DWORD(module.count))
        guard length > 0, length < module.count else { throw CocoaError(.fileNoSuchFile) }
        let launcher = URL(fileURLWithPath: String(decoding: module.prefix(Int(length)), as: UTF16.self))
        let directory = launcher.deletingLastPathComponent()
        let host = directory.appendingPathComponent("CraHost.exe")
        guard let hostPath = realpath(host.path, nil) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: host.path])
        }
        defer { free(hostPath) }

        // Application arguments stay separate from Chromium's strict native launch switches.
        let projected = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
        let projectedName = Array("CRA_WINDOWS_APP_ARGUMENTS".utf16) + [0]
        let projectedValue = Array(projected.utf16) + [0]
        guard projectedName.withUnsafeBufferPointer({ name in
            projectedValue.withUnsafeBufferPointer { SetEnvironmentVariableW(name.baseAddress, $0.baseAddress) }
        }) else { throw win32Error() }

        let executable = String(cString: hostPath)
        let application = Array(executable.utf16) + [0]
        var command = Array("\"\(executable)\" --cra-hosted-browser \"--user-data-dir=\(String(cString: profilePath))\"".utf16) + [0]
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var child = PROCESS_INFORMATION()
        let launched = application.withUnsafeBufferPointer { path in
            command.withUnsafeMutableBufferPointer {
                CreateProcessW(path.baseAddress, $0.baseAddress, nil, nil, false, 0, nil, nil, &startup, &child)
            }
        }
        guard launched else { throw win32Error() }
        CloseHandle(child.hThread)
        CloseHandle(child.hProcess)
    }

    private static func win32Error() -> NSError {
        NSError(domain: "Win32", code: Int(GetLastError()))
    }
}
