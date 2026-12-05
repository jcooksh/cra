import AppKit
import Foundation
import WinSDK

@MainActor
private final class WindowGeometryChecks: NSApplicationDelegate, NSWindowDelegate {
    private let owner = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 570, height: 370),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let strip = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private var observations: [NSObjectProtocol] = []
    private var events: [String] = []
    private var laidOut = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        owner.title = "Cra window geometry notifications"
        owner.contentView = NSView(frame: .zero)
        owner.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { self.run() }
    }

    private func follow(_ window: NSWindow, name: Notification.Name, label: String, placeStrip: Bool) {
        observations.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow else { return }
                self.laidOut = self.laidOut && note.userInfo == nil && window.contentView?.bounds.size == window.frame.size
                self.events.append(label)
                if placeStrip { self.placeStrip() }
            }
        })
    }

    func windowDidResize(_ notification: Notification) { events.append("delegate resize") }
    func windowDidMove(_ notification: Notification) { events.append("delegate move") }

    private func placeStrip() {
        strip.setFrame(PageHostStrip.frame(over: owner.frame), display: false)
    }

    private var stripIsAligned: Bool {
        let expected = PageHostStrip.frame(over: owner.frame)
        let scale = max(1, owner.backingScaleFactor)
        return strip.nativeWindowHandle != nil && zip(
            [strip.frame.minX, strip.frame.maxY, strip.frame.width, strip.frame.height],
            [expected.minX, expected.maxY, expected.width, expected.height]
        ).allSatisfy { abs($0.0 - $0.1) * scale <= 1.01 }
    }

    private func run() {
        guard let hwnd = owner.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, MonitorFromWindow(hwnd, 2) == MonitorFromPoint(POINT(x: 0, y: 0), 1) else {
            return finish(false, "owning HWND is not foreground on the primary monitor")
        }
        _ = ShowWindow(hwnd, SW_RESTORE)
        strip.alphaValue = 0
        placeStrip()
        owner.addChildWindow(strip, ordered: .above)
        guard stripIsAligned else { return finish(false, "initial page host strip is not aligned") }

        owner.delegate = self
        follow(owner, name: NSWindow.didMoveNotification, label: "move", placeStrip: true)
        follow(owner, name: NSWindow.didResizeNotification, label: "resize", placeStrip: true)

        owner.setFrameOrigin(NSPoint(x: owner.frame.minX + 26, y: owner.frame.minY))
        guard events == ["delegate move", "move"], stripIsAligned else { return finish(false, "move \(events)") }

        events.removeAll()
        var rect = RECT()
        let stationary = UINT(SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER)
        guard GetWindowRect(hwnd, &rect),
              SetWindowPos(hwnd, nil, 0, 0, rect.right - rect.left + 40, rect.bottom - rect.top, stationary),
              events == ["delegate resize", "resize"], stripIsAligned else { return finish(false, "resize \(events)") }

        events.removeAll()
        let sameOrder = UINT(SWP_NOACTIVATE | SWP_NOZORDER)
        guard GetWindowRect(hwnd, &rect),
              SetWindowPos(hwnd, nil, rect.left + 24, rect.top + 14, rect.right - rect.left + 33,
                           rect.bottom - rect.top + 24, sameOrder),
              events == ["delegate resize", "resize"], stripIsAligned else { return finish(false, "combined change \(events)") }

        events.removeAll()
        owner.setFrame(owner.frame, display: false)
        guard events.isEmpty else { return finish(false, "unchanged frame \(events)") }

        let hidden = NSWindow(contentRect: owner.frame, styleMask: [.titled], backing: .buffered, defer: false)
        hidden.contentView = NSView(frame: .zero)
        hidden.delegate = self
        follow(hidden, name: NSWindow.didMoveNotification, label: "hidden move", placeStrip: false)
        hidden.setFrameOrigin(NSPoint(x: hidden.frame.minX + 18, y: hidden.frame.minY))
        guard hidden.nativeWindowHandle == nil, laidOut, events == ["delegate move", "hidden move"] else {
            return finish(false, "unrealized window \(events), laid out \(laidOut)")
        }

        finish(true, "real HWND move/resize delivered one Cocoa notification after layout and kept the original page host strip aligned")
    }

    private func finish(_ passed: Bool, _ message: String) {
        observations.forEach(NotificationCenter.default.removeObserver)
        var receipt = (passed ? "PASS " : "FAIL ") + message
        if passed { receipt += "\nPASS Cocoa delegate ordering, resize-only combined changes, silent no-op, and unrealized frame change\nPASS framework integration finished" }
        print(receipt)
        if let index = CommandLine.arguments.firstIndex(of: "--result"), CommandLine.arguments.indices.contains(index + 1) {
            try? (receipt + "\n").write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
        }
        strip.close()
        owner.close()
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = WindowGeometryChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
