import CraSandboxInstallAccess
import CraUpdateHost
import Foundation
import WinSDK
import ucrt

@main
struct WindowsLauncher {
    static func main() {
        // Velopack handles its maintenance invocations before Cra opens any profile data.
        CraUpdateInitializeLauncher { _, _ in WindowsNotificationIdentity.uninstall() }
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

    private static func containsFile(_ name: String, in directory: URL) -> Bool {
        var isDirectory = ObjCBool(false)
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    private static func launch(arguments: [String]) throws {
        let files = FileManager.default
        var module = [WCHAR](repeating: 0, count: 32768)
        let length = GetModuleFileNameW(nil, &module, DWORD(module.count))
        guard length > 0, length < module.count else { throw CocoaError(.fileNoSuchFile) }
        let launcher = URL(fileURLWithPath: String(decoding: module.prefix(Int(length)), as: UTF16.self))
        let directory = launcher.deletingLastPathComponent()
        let host = directory.appendingPathComponent("CraHost.exe")
        let appArguments: [String]
        if arguments.first?.hasPrefix(WindowsApplicationRelaunch.option) == true {
            guard arguments.count == 1, let request = WindowsApplicationRelaunch(argument: arguments[0]) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try request.waitForHost(at: host)
            appArguments = []
        } else {
            appArguments = arguments
        }
        guard let hostPath = realpath(host.path, nil) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: host.path])
        }
        defer { free(hostPath) }

        // Velopack replaces this directory during upgrades. Establish the same
        // install-file permissions as Chromium before starting its sandbox.
        if directory.lastPathComponent.caseInsensitiveCompare("current") == .orderedSame,
           containsFile("sq.version", in: directory),
           containsFile("Update.exe", in: directory.deletingLastPathComponent()) {
            let path = Array(directory.path.utf16) + [0]
            let error = path.withUnsafeBufferPointer { CraEnsureSandboxInstallAccess($0.baseAddress) }
            guard error == ERROR_SUCCESS else { throw NSError(domain: "Win32", code: Int(error)) }
        }

        let profile = DataFolderPath.craChromiumDirectory
        try files.createDirectory(at: profile, withIntermediateDirectories: true)
        guard let profilePath = realpath(profile.path, nil) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: profile.path])
        }
        defer { free(profilePath) }

        // Application arguments stay separate from Chromium's strict native launch switches.
        let projected = try WindowsLaunchArguments.project(appArguments)
        let projectedName = Array(WindowsLaunchArguments.environmentKey.utf16) + [0]
        let projectedValue = Array(projected.utf16) + [0]
        guard projectedName.withUnsafeBufferPointer({ name in
            projectedValue.withUnsafeBufferPointer { SetEnvironmentVariableW(name.baseAddress, $0.baseAddress) }
        }) else { throw win32Error() }

        let executable = String(cString: hostPath)
        let application = Array(executable.utf16) + [0]
        var command = Array("\"\(executable)\" --cra-hosted-browser \"--user-data-dir=\(String(cString: profilePath))\"".utf16) + [0]
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)

        // Bind CraHost.exe's standard handles to NUL and spawn with CREATE_NO_WINDOW
        // so Chromium's --enable-logging (RouteStdioToConsole) sees valid stdio streams
        // and does not allocate a visible console window via AllocConsole().
        var security = SECURITY_ATTRIBUTES()
        security.nLength = DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size)
        security.bInheritHandle = true
        let nulDevice = Array("NUL".utf16) + [0]
        let nulHandle: HANDLE? = nulDevice.withUnsafeBufferPointer { device in
            CreateFileW(
                device.baseAddress,
                DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE),
                &security,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_ATTRIBUTE_NORMAL),
                nil
            )
        }
        let validNullHandle: HANDLE? = (nulHandle != nil && nulHandle != INVALID_HANDLE_VALUE) ? nulHandle : nil
        defer {
            if let validNullHandle {
                CloseHandle(validNullHandle)
            }
        }
        if let validNullHandle {
            startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
            startup.hStdInput = validNullHandle
            startup.hStdOutput = validNullHandle
            startup.hStdError = validNullHandle
        }

        var child = PROCESS_INFORMATION()
        let launched = application.withUnsafeBufferPointer { path in
            command.withUnsafeMutableBufferPointer {
                CreateProcessW(
                    path.baseAddress,
                    $0.baseAddress,
                    nil,
                    nil,
                    validNullHandle != nil ? true : false,
                    DWORD(CREATE_NO_WINDOW),
                    nil,
                    nil,
                    &startup,
                    &child
                )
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
