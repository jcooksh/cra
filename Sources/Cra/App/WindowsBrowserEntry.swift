#if os(Windows)
import AppKit
import CraCEF
import CraWindowsBrowserEntry
import Foundation
import WinSDK

@_cdecl("CraStartWindowsBrowser")
public func craStartWindowsBrowser(_ startup: UnsafePointer<CraWindowsBrowserStartup>?) -> Int32 {
    // Cra.exe passes app-only arguments separately from Chromium's native flags.
    let projection = ProcessInfo.processInfo.environment[WindowsLaunchArguments.environmentKey]
    if projection != nil {
        // The browser has its own copy. Its renderer and utility processes do
        // not need to inherit the launcher payload or the URLs it contains.
        let key = Array(WindowsLaunchArguments.environmentKey.utf16) + [0]
        guard SetEnvironmentVariableW(key, nil) else { return 1 }
    }
    guard let arguments = WindowsLaunchArguments(programName: CommandLine.arguments.first ?? "CraHost.exe",
                                                 projection: projection) else { return 1 }
    return CraWindowsBrowserHost.run(startup, launchURLs: arguments.webURLs, didBecomeReady: {
        WindowsHostedPointer.install()
        WindowsHostedPointer.installZoomShortcuts()
        CraApplication.shared.finishLaunching()
    }) {
        runCraApplication(arguments: arguments.commandLine, launchURLs: arguments.webURLs)
    }
}
#endif
