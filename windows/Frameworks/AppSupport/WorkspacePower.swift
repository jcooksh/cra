import AppKit
import Foundation
import IOKitPowerSources

extension NSWorkspace {
    public static let willSleepNotification = Notification.Name("NSWorkspaceWillSleepNotification")
    public static let didWakeNotification = Notification.Name("NSWorkspaceDidWakeNotification")
}

@MainActor
enum WindowsWorkspacePower {
    private static var observation: WindowsSystemPowerObservation?

    static func start() {
        guard observation == nil else { return }
        let workspace = NSWorkspace.shared
        let notifications = workspace.notificationCenter
        observation = WindowsSystemPowerObservation { event in
            let name = event == .willSleep ? NSWorkspace.willSleepNotification : NSWorkspace.didWakeNotification
            notifications.post(name: name, object: NSWorkspace.shared)
        }
        if observation == nil { NSLog("Cra: could not observe Windows system sleep and wake notifications") }
    }

    static func stop() { observation = nil }
}
