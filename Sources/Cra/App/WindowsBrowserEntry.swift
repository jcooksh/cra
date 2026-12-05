#if os(Windows)
import AppKit
import CraCEF
import CraWindowsBrowserEntry
import Foundation

@_cdecl("CraStartWindowsBrowser")
public func craStartWindowsBrowser(_ startup: UnsafePointer<CraWindowsBrowserStartup>?) -> Int32 {
    // Cra.exe passes app-only arguments separately from Chromium's native flags.
    var arguments = [CommandLine.arguments.first ?? "CraHost.exe"]
    if let projected = ProcessInfo.processInfo.environment["CRA_WINDOWS_APP_ARGUMENTS"] {
        guard let extra = try? JSONDecoder().decode([String].self, from: Data(projected.utf8)) else { return 1 }
        arguments += extra
    }
    return CraWindowsBrowserHost.run(startup, didBecomeReady: { NSApplication.shared.finishLaunching() }) {
        runCraApplication(arguments: arguments)
    }
}
#endif
