#if os(Windows)
@_spi(WindowsHosting) import AppKit
import Foundation

/// The native Windows launcher owns Chromium's UI thread. The original Swift
/// startup and the launcher's ready callback must use the same AppKit instance.
@MainActor
public enum CraApplication {
    public private(set) static var backgroundActivations = 0
    public static let shared: NSApplication = {
        let app = NSApplication.shared
        let backgroundTest = ProcessInfo.processInfo.environment["CRA_TEST_BACKGROUND"] == "1"
        app.allowsHostedActivation = { active in
            if !active { backgroundActivations += 1 }
            return !backgroundTest
        }
        return app
    }()
}
#endif
