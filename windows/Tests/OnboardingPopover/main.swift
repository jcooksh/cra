@_spi(WindowsHosting) import AppKit
import Foundation
import SwiftUI
import WinSDK

@MainActor
private final class Checks: NSApplicationDelegate, NSPopoverDelegate {
    private let owner = NSWindow(contentRect: NSRect(x: 40, y: 50, width: 560, height: 440),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let board = NSPasteboard(name: .init("CraPopoverProof-\(UUID().uuidString)"))
    private let report = ImportReport(.tabs, copied: 4, skipped: (1...12).map { index in
        let path = index == 1 ? String(repeating: "full-address-segment/", count: 5) : ""
        return ImportSkip(title: "Skipped item \(index)", url: "https://fixture.invalid/\(path)\(index)", reason: .notAWebPage)
    })
    private var evidence: [String] = []
    private weak var direct: NSPopover?
    private var lifecycle: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        owner.title = "Cra onboarded import details"
        owner.backgroundColor = .white
        owner.makeKeyAndOrderFront(nil)
        later {
            guard let monitor = self.owner.screen, self.foreground(self.owner) != nil else { return self.fail("the owner appears on primary") }
            let work = monitor.visibleFrame
            self.owner.setFrame(NSRect(x: work.minX + 50, y: work.minY + 360, width: 560, height: 400), display: true, on: monitor)
            self.owner.contentView = NSHostingView(rootView: self.content)
            self.later { self.openReport() }
        }
    }

    private var content: some View {
        HStack(spacing: 40) {
            CategoryTile(category: .init(id: "tabs", title: "Tabs", symbol: "globe", detail: "\(report.summary) from the browser history and bookmarks", state: .done, report: report),
                         c: ImportColors(dark: false), reportPasteboard: board)
            Button("Outside") {}.frame(width: 100)
        }
        .frame(width: 440, height: 180)
    }

    private var category: NSView? {
        descendants(owner.contentView).first {
            $0.accessibilityRole() == .button && $0.combinesAccessibilityChildren &&
                descendants($0).contains { ($0 as? NSTextField)?.stringValue == "Tabs" }
        }
    }

    private var child: NSWindow? { owner.childWindows?.first(where: { $0.isVisible }) }

    private func openReport() {
        guard let category,
              descendants(category).contains(where: { view in
                  (view as? NSTextField)?.stringValue == "\(report.shortSummary) ›" && !view.visibleRect.isEmpty
              }),
              click(category, in: owner) else { return fail("native pointer opens the original Tabs tile") }
        later {
            guard let child = self.child, let hwnd = self.foreground(child),
                  let anchor = self.category, let copy = self.descendants(child.contentView).compactMap({ $0 as? NSButton }).first(where: { button in
                      self.descendants(button).contains { ($0 as? NSTextField)?.stringValue == "Copy" }
                  }),
                  self.text("12 not imported", in: child), self.text("Skipped item 1", in: child),
                  self.text("Not a web page", in: child),
                  self.descendants(child.contentView).compactMap({ $0 as? NSTextField }).contains(where: {
                      $0.stringValue == self.report.skipped[0].url && $0.lineBreakMode == .byTruncatingMiddle && $0.isSelectable
                  }) else { return self.fail("original report labels, reasons and Copy render in the real popup") }
            let target = self.owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let nativeOwner = self.owner.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
            self.check(GetWindow(hwnd, UINT(GW_OWNER)) == nativeOwner && abs(child.frame.maxY - target.minY + 6) < 2 &&
                       abs(child.frame.midX - target.midX) < 2 && child.frame.height > 290 && child.frame.height < 350,
                       "the native owned popup is anchored below its original tile at measured report height (\(child.frame))")
            self.selectFullAddress(in: child, copy: copy, hwnd: hwnd)
        }
    }

    private func selectFullAddress(in child: NSWindow, copy: NSButton, hwnd: HWND) {
        guard let address = descendants(child.contentView).compactMap({ $0 as? NSTextField }).first(where: {
            $0.stringValue == report.skipped[0].url
        }), click(address, in: child) else { return fail("native pointer focuses a selectable report address") }
        later {
            guard self.foreground(child) == hwnd, address.currentEditor() != nil else {
                return self.fail("original selected text uses a focused Windows field editor")
            }
            var select = [self.key(WORD(VK_CONTROL)), self.key(WORD(0x41)), self.key(WORD(0x41), released: true),
                          self.key(WORD(VK_CONTROL), released: true)]
            guard self.send(&select) else { return self.fail("Windows Ctrl+A reached the original address field") }
            self.later {
                self.check(address.currentEditor()?.selectedRange.length == self.report.skipped[0].url.utf16.count,
                           "native selection covers the full original address behind middle truncation")
                _ = child.makeFirstResponder(nil)
                self.scrollAndCopy(in: child, copy: copy, hwnd: hwnd)
            }
        }
    }

    private func scrollAndCopy(in child: NSWindow, copy: NSButton, hwnd: HWND) {
        guard let scroll = self.descendants(child.contentView).compactMap({ $0 as? NSScrollView }).first,
              self.movePointer(scroll, in: child) else { return self.fail("the original report scroll view receives input") }
        var wheel = Array(repeating: self.mouse(DWORD(MOUSEEVENTF_WHEEL), data: DWORD(bitPattern: -120)), count: 16)
        guard self.send(&wheel) else { return self.fail("Windows wheel reached popup") }
        self.later {
            self.check(abs(scroll.documentVisibleRect.minY) > 5 &&
                       self.descendants(child.contentView).contains(where: {
                           ($0 as? NSTextField)?.stringValue == "Skipped item 12" && !$0.visibleRect.isEmpty
                       }),
                       "native vertical scrolling reaches the last original skipped row")
            guard self.click(copy, in: child) else { return self.fail("original Copy receives a native click") }
            self.later {
                self.check(self.board.string(forType: .string) == self.report.plainText && self.child === child,
                           "original Copy exports every report row to an isolated named pasteboard and leaves details open")
                guard self.foreground(child) == hwnd else { return self.fail("the owned popup holds keyboard focus") }
                var escape = [self.key(WORD(VK_ESCAPE)), self.key(WORD(VK_ESCAPE), released: true)]
                guard self.send(&escape) else { return self.fail("Windows Escape reached the popup") }
                self.later { self.afterEscape() }
            }
        }
    }

    private func afterEscape() {
        check(child == nil, "Escape closes the native popup and resets SwiftUI presentation")
        guard let category, category.accessibilityPerformPress() else {
            return fail("the original accessibility button action reopens the tile after Escape")
        }
        later {
            guard let child = self.child, self.foreground(child) != nil, let outside = self.button("Outside", in: self.owner),
                  self.click(outside, in: self.owner, active: child) else {
                return self.fail("reopened original popup leaves the owner accessible for outside-click dismissal")
            }
            self.later {
                self.check(self.child == nil, "clicking its owner outside the popup dismisses it")
                self.openDirectPopover()
            }
        }
    }

    private func openDirectPopover() {
        guard let category else { return fail("direct AppKit popover has a real anchor") }
        let popover = NSPopover()
        popover.delegate = self
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.contentViewController = NSViewController(view: NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 70)))
        popover.contentSize = NSSize(width: 120, height: 70)
        popover.show(relativeTo: category.bounds, of: category, preferredEdge: .maxX)
        direct = popover
        later {
            guard let direct = self.direct, let popup = self.child else { return self.fail("locally created popover is retained while shown") }
            let frame = popup.frame
            self.owner.setFrameOrigin(NSPoint(x: self.owner.frame.minX + 40, y: self.owner.frame.minY + 24))
            self.later {
                self.check(direct.isShown && NSPopover.isPresenting(in: popup) && abs(popup.frame.minX - frame.minX - 40) < 2 &&
                           abs(popup.frame.minY - frame.minY - 24) < 2 && self.lifecycle == ["will show", "did show"],
                           "programmatic AppKit popup stays anchored while its owner moves")
                direct.performClose(nil)
                self.check(direct.isShown, "the popover delegate can veto performClose")
                self.owner.close()
                self.later {
                    self.check(self.child == nil && !direct.isShown && !NSApp.windows.contains { $0 === popup } &&
                               self.lifecycle == ["will show", "did show", "will close", "did close"],
                               "closing the owner destroys the native popup and completes one delegate lifecycle")
                    self.finish()
                }
            }
        }
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool { false }
    func popoverWillShow(_ notification: Notification) { lifecycle.append("will show") }
    func popoverDidShow(_ notification: Notification) { lifecycle.append("did show") }
    func popoverWillClose(_ notification: Notification) { lifecycle.append("will close") }
    func popoverDidClose(_ notification: Notification) { lifecycle.append("did close") }

    private func descendants(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap(descendants)
    }

    private func button(_ label: String, in window: NSWindow) -> NSButton? {
        descendants(window.contentView).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label }
    }

    private func text(_ label: String, in window: NSWindow) -> Bool {
        descendants(window.contentView).compactMap { $0 as? NSTextField }.contains { $0.stringValue == label }
    }

    private func foreground(_ window: NSWindow) -> HWND? {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), IsWindowVisible(hwnd) else { return nil }
        return hwnd
    }

    private func movePointer(_ view: NSView, in window: NSWindow, active: NSWindow? = nil) -> Bool {
        guard foreground(active ?? window) != nil, view.window === window, !view.visibleRect.isEmpty,
              let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return false }
        let point = view.convert(NSPoint(x: view.visibleRect.midX, y: view.visibleRect.midY), to: nil)
        let scale = window.backingScaleFactor
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return false }
        var screen = POINT(x: Int32((point.x * scale).rounded()), y: client.bottom - Int32((point.y * scale).rounded()))
        return ClientToScreen(hwnd, &screen) && WindowFromPoint(screen) == hwnd && SetCursorPos(screen.x, screen.y)
    }

    private func click(_ view: NSView, in window: NSWindow, active: NSWindow? = nil) -> Bool {
        guard movePointer(view, in: window, active: active) else { return false }
        var inputs = [mouse(DWORD(MOUSEEVENTF_LEFTDOWN)), mouse(DWORD(MOUSEEVENTF_LEFTUP))]
        return send(&inputs)
    }

    private func mouse(_ flags: DWORD, data: DWORD = 0) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_MOUSE)
        event.mi.dwFlags = flags
        event.mi.mouseData = data
        return event
    }

    private func key(_ code: WORD, released: Bool = false) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_KEYBOARD)
        event.ki.wVk = code
        event.ki.dwFlags = released ? DWORD(KEYEVENTF_KEYUP) : 0
        return event
    }

    private func send(_ inputs: inout [INPUT]) -> Bool {
        SendInput(UINT(inputs.count), &inputs, Int32(MemoryLayout<INPUT>.size)) == UINT(inputs.count)
    }

    private func later(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: action)
    }

    private func check(_ ok: Bool, _ label: String) { evidence.append((ok ? "PASS " : "FAIL ") + label) }
    private func fail(_ label: String) { check(false, label); finish() }

    private func finish() {
        let ok = evidence.count == 9 && evidence.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { evidence.append("PASS framework integration finished") }
        let output = evidence.joined(separator: "\n") + "\n"
        print(output)
        if let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count {
            try? output.write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
        }
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = Checks()
    NSApplication.shared.delegate = checks
    withExtendedLifetime(checks) { NSApplication.shared.run() }
}
