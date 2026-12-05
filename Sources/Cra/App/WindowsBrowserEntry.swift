#if os(Windows)
import AppKit
import CraCEF
import CraWindowsBrowserEntry
import Foundation

@_cdecl("CraStartWindowsBrowser")
public func craStartWindowsBrowser(_ startup: UnsafePointer<CraWindowsBrowserStartup>?) -> Int32 {
    // Cra.exe passes app-only arguments separately from Chromium's native flags.
    let projection = ProcessInfo.processInfo.environment[WindowsLaunchArguments.environmentKey]
    guard let arguments = WindowsLaunchArguments(programName: CommandLine.arguments.first ?? "CraHost.exe",
                                                 projection: projection) else { return 1 }
    return CraWindowsBrowserHost.run(startup, didBecomeReady: { NSApplication.shared.finishLaunching() }) {
        runCraApplication(arguments: arguments.commandLine, launchURLs: arguments.webURLs)
    }
}
#endif
