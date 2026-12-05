import AppKit
import Foundation

@MainActor
private final class HostedQuitDelegate: NSApplicationDelegate {
    var confirmations = 0
    var notifications = 0

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        confirmations += 1
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { notifications += 1 }
}

@MainActor
func checkHostedQuit() -> [(Bool, String)] {
    let app = NSApplication.shared
    let delegate = HostedQuitDelegate()
    let previous = app.delegate
    app.delegate = delegate
    defer { app.delegate = previous }
    var requests = 0
    var canStart = true
    guard app.useHostedBrowserTermination({ requests += 1; return canStart }) else {
        return [(false, "install the browser termination handler while the app is idle")]
    }

    app.terminate(nil)
    let waitedForApp = delegate.confirmations == 1 && requests == 0 && delegate.notifications == 0
    app.reply(toApplicationShouldTerminate: true)
    app.terminate(nil)
    let waitedForBrowser = delegate.confirmations == 1 && requests == 1 && delegate.notifications == 0
    let cancelled = app.cancelHostedBrowserTermination()
    let duplicateCancel = app.cancelHostedBrowserTermination()

    canStart = false
    app.terminate(nil)
    app.reply(toApplicationShouldTerminate: true)
    let refused = delegate.confirmations == 2 && requests == 2 && delegate.notifications == 0

    canStart = true
    app.terminate(nil)
    app.reply(toApplicationShouldTerminate: true)
    let retried = delegate.confirmations == 3 && requests == 3 && delegate.notifications == 0
    app.completeHostedBrowserTermination()
    app.completeHostedBrowserTermination()
    app.terminate(nil)

    return [
        (waitedForApp, "a hosted quit waits for the original application delegate's reply"),
        (waitedForBrowser, "app approval requests Chromium quit without firing willTerminate or starting a duplicate"),
        (cancelled && !duplicateCancel, "a pending Chromium quit can be cancelled exactly once"),
        (refused && retried, "a cancelled or unqueued Chromium quit allows the next application confirmation"),
        (delegate.confirmations == 3 && delegate.notifications == 1, "Chromium's accepted result delivers one termination notification"),
    ]
}
