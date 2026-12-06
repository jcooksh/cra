import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class HistoryMenuChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 80, y: 60, width: 680, height: 500),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let controller = SidebarCreationMenuController()
    private var picks: [Int?] = []
    private var newTabs: [Int] = []
    private var addedTab = false
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let content = window.contentView else { finish(); return }
        let title = "A long page title with browser history data"
        let history = BackForwardMenuView(items: [
            BackForwardMenuItem(title: "First article", icon: nil, flip: false),
            BackForwardMenuItem(title: title, icon: nil, flip: false)
        ]) { [weak self] in self?.picks.append($0) }
        history.onNewTab = { [weak self] in self?.newTabs.append($0) }
        history.frame.origin = NSPoint(x: 28, y: 370)
        content.addSubview(history)

        let anchor = NSButton(title: "New", target: nil, action: nil)
        anchor.frame = NSRect(x: 307, y: 95, width: 64, height: 28)
        content.addSubview(anchor)
        guard PlatformWindow(window: window).open(title: "Cra history and sidebar menus", maximized: true) else {
            finish()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
            checkHistory(history, title: title)
            checkSidebar(anchor: anchor)
        }
    }

    private func checkHistory(_ history: BackForwardMenuView, title: String) {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                  MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "history on the primary monitor"); return
        }
        check(true, "history on the primary monitor")
        let attributes: [NSAttributedString.Key: Any] = [.font: BackForwardMenuView.titleFont]
        let fitted = BackForwardMenuView.fitted(title)
        check(fitted.hasSuffix("…") && (fitted as NSString).size(withAttributes: attributes).width <= BackForwardMenu.Layout.titleWidth,
              "original history title fits using point drawing metrics")
        typealias L = BackForwardMenu.Layout
        let first = L.rowRect(0)
        let titleX = L.margin + L.titleX
        let titleWidth = ("First article" as NSString).size(withAttributes: attributes).width
        let ink = history.convert(NSRect(x: titleX, y: first.minY + 4, width: titleWidth, height: first.height - 8), to: nil)
        let blankX = max(titleX + titleWidth + 5, first.midX)
        let blank = history.convert(NSRect(x: blankX, y: first.minY + 4, width: 32, height: first.height - 8), to: nil)
        check(lightPixels(in: ink, hwnd: hwnd) > 10 && lightPixels(in: blank, hwnd: hwnd) == 0,
              "original white history title draws once at its original x coordinate")

        let second = L.rowRect(1)
        let point = history.convert(NSPoint(x: second.midX, y: second.midY), to: nil)
        mouse(WM_MOUSEMOVE, point: point, hwnd: hwnd)
        mouse(WM_LBUTTONDOWN, point: point, hwnd: hwnd, flags: WPARAM(MK_LBUTTON))
        mouse(WM_LBUTTONUP, point: point, hwnd: hwnd)
        check(history.selected == 1 && picks == [1], "native hover and click select the original history row")

        let row = history.viewWithTag(0) as? NSButton
        check(row?.title == "First article" && row?.cell?.controlView === row &&
              row?.accessibilityPerformPress() == true && picks == [1, 0],
              "original accessible row dispatches its tagged cell action")
        let commandReturn = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, characters: "\r",
                                            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        check(commandReturn.map { history.handleKey($0) } == true && newTabs == [1],
              "original command-return opens selected history in a new tab")
        history.removeFromSuperview()
    }

    private func checkSidebar(anchor: NSButton) {
        let items = [
            SidebarCreationMenuItem(title: "Disabled", symbol: "plus", shortcut: "", enabled: false, action: {}),
            SidebarCreationMenuItem(title: "New Tab", symbol: "plus", shortcut: "⌃⇧=", enabled: true,
                                    action: { [weak self] in self?.addedTab = true })
        ]
        controller.toggle(from: anchor, items: items) { _ in }
        guard let sidebar = controller.content as? SidebarCreationMenuView, let popup = sidebar.window else {
            check(false, "original sidebar menu opened as owned Windows popup"); finish(); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
            check(controller.isOpen && popup.parent === window && popup.nativeWindowHandle != nil,
                  "original sidebar menu opened as owned Windows popup")
            let disabled = sidebar.viewWithTag(0) as? NSButton
            let enabled = sidebar.viewWithTag(1) as? NSButton
            check(disabled?.accessibilityPerformPress() == false && enabled?.accessibilityPerformPress() == true &&
                  addedTab && !controller.isOpen, "only enabled original sidebar cell performs its action")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
                check(popup.nativeWindowHandle == nil, "original close animation disposes of the Windows popup")
                let text: NSString = "WW"
                let font = NSFont.systemFont(ofSize: 12)
                check(text.size(withAttributes: [.font: font, .kern: 2.5]).width > text.size(withAttributes: [.font: font]).width,
                      "original shortcut letter spacing participates in measurement")
                finish()
            }
        }
    }

    private func mouse(_ message: Int32, point: NSPoint, hwnd: HWND, flags: WPARAM = 0) {
        let scale = window.backingScaleFactor
        let x = Int16(clamping: Int((point.x * scale).rounded()))
        let y = Int16(clamping: Int(((window.frame.height - point.y) * scale).rounded()))
        let position = LPARAM(UInt32(UInt16(bitPattern: x)) | (UInt32(UInt16(bitPattern: y)) << 16))
        _ = SendMessageW(hwnd, UINT(message), flags, position)
    }

    private func lightPixels(in rect: NSRect, hwnd: HWND) -> Int {
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return 0 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        let left = Int32((rect.minX * scale).rounded(.up))
        let top = Int32(((window.frame.height - rect.maxY) * scale).rounded(.up))
        let width = Int32((rect.width * scale).rounded(.down))
        let height = Int32((rect.height * scale).rounded(.down))
        guard width > 0, height > 0 else { return 0 }
        var count = 0
        for y in top ..< top + height {
            for x in left ..< left + width {
                let pixel = GetPixel(dc, x, y)
                if pixel != CLR_INVALID && pixel & 0xff >= 130 { count += 1 }
            }
        }
        return count
    }

    private func check(_ passed: Bool, _ label: String) {
        results.append((passed ? "PASS " : "FAIL ") + label)
    }

    private func finish() {
        let success = results.count == 10 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = HistoryMenuChecks()
    NSApplication.shared.delegate = test
    NSApplication.shared.run()
}
