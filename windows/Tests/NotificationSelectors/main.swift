import AppKit
import Foundation
#if os(Windows)
import WinSDK
#endif

private let change = Notification.Name("CraNotificationSelectorFixture")
private let alternate = Notification.Name("CraNotificationSelectorAlternate")

private final class Receiver: NSObject {
    var values: [Int] = []
    var ticks = 0

    func watch(_ source: NSObject) {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(changeReceived(_:)), name: change, object: source)
        center.addObserver(self, selector: #selector(ticked), name: alternate, object: source)
    }

    @objc private func changeReceived(_ note: Notification) {
        if let value = note.userInfo?["value"] as? Int { values.append(value) }
    }

    @objc private func ticked() { ticks += 1 }
}

private func verifyRegistration() -> Bool {
    let center = NotificationCenter.default
    let source = NSObject()
    let unrelated = NSObject()
    let receiver = Receiver()
    receiver.watch(source)
    receiver.watch(unrelated)
    center.post(name: change, object: unrelated, userInfo: ["value": 2])
    center.post(name: change, object: source, userInfo: ["value": 3])
    center.removeObserver(receiver, name: change, object: unrelated)
    center.post(name: change, object: unrelated, userInfo: ["value": 5])
    center.post(name: change, object: source, userInfo: ["value": 7])
    center.post(name: alternate, object: unrelated)
    center.removeObserver(receiver, name: alternate, object: nil)
    center.post(name: alternate, object: source)
    center.removeObserver(receiver)
    center.post(name: change, object: source, userInfo: ["value": 11])
    guard receiver.values == [2, 3, 7], receiver.ticks == 1 else { return false }

    weak var weakObserver: Receiver?
    do {
        let observer = Receiver()
        weakObserver = observer
        observer.watch(source)
    }
    guard weakObserver == nil else { return false }
    center.post(name: change, object: source, userInfo: ["value": 13])

    weak var weakSource: NSObject?
    do {
        let filtered = NSObject()
        weakSource = filtered
        receiver.watch(filtered)
    }
    return weakSource == nil
}

#if os(Windows)
@MainActor
private final class ApplicationChecks: NSApplicationDelegate {
    let owner = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 600, height: 400),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    let other = NSWindow()
    let displayChange = Notification.Name("CraNotificationDisplayFixture")
    private var refreshes = 0
    private lazy var notifications = NowPlayingFillNotifications(displayChange: displayChange) { [weak self] in
        self?.refreshes += 1
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        owner.title = "Cra Now Playing notification selectors"
        owner.contentView = NSView(frame: .zero)
        notifications.bound(to: owner)
        owner.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { self.run() }
    }

    private func run() {
        guard verifyRegistration() else { return finish(false, "posted notification payload, filtering, removal or weak lifetime") }
        guard let handle = owner.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == handle, IsWindowVisible(handle) else {
            return finish(false, "original Now Playing fill needs its native foreground window")
        }
        owner.toggleFullScreen(nil)
        guard owner.styleMask.contains(.fullScreen), notifications.fullScreen else {
            return finish(false, "original Now Playing observer did not follow the real fullscreen entry")
        }
        owner.toggleFullScreen(nil)
        guard !owner.styleMask.contains(.fullScreen), !notifications.fullScreen else {
            return finish(false, "original Now Playing observer did not follow the real fullscreen exit")
        }
        notifications.bound(to: other)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: owner)
        guard !notifications.fullScreen else { return finish(false, "old window still owns the reparented observer") }
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: other)
        guard notifications.fullScreen else { return finish(false, "new window did not own the reparented observer") }
        notifications.bound(to: nil)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: other)
        guard !notifications.fullScreen else { return finish(false, "detached Now Playing still observes its old window") }
        let before = refreshes
        NotificationCenter.default.post(name: displayChange, object: nil)
        guard refreshes == before + 1 else { return finish(false, "original Now Playing display observer was lost on unbinding") }
        finish(true, "real fullscreen notifications reached Now Playing and rebinding removed old window observers")
    }

    private func finish(_ passed: Bool, _ message: String) {
        var receipt = (passed ? "PASS " : "FAIL ") + message
        if passed {
            receipt += "\nPASS selector sender payload, name/object filtering, removal and weak observer/source lifetime"
            receipt += "\nPASS framework integration finished"
        }
        print(receipt)
        if let index = CommandLine.arguments.firstIndex(of: "--result"), CommandLine.arguments.indices.contains(index + 1) {
            try? (receipt + "\n").write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
        }
        owner.close()
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = ApplicationChecks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
#else
precondition(verifyRegistration())
print("PASS native NotificationCenter sender, name/object removal and weak lifetime")
#endif
