import AppKit
import Dispatch
import Foundation
import WinSDK

private final class FlippedDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class SidebarScrollChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let strip = SpacesStripScrollView(frame: NSRect(x: 55, y: 130, width: 310, height: 220))
    private let list = SidebarListScrollView(frame: NSRect(x: 0, y: 0, width: 250, height: 150))
    private let cards = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 800, height: 220))
    private let rows = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 250, height: 570))
    private let row = NSView(frame: NSRect(x: 10, y: 130, width: 180, height: 60))
    private var results: [String] = []
    private var boundsObserver: NSObjectProtocol?
    private var notifiedY: [CGFloat] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let content = window.contentView else { finish(); return }
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.white.cgColor
        strip.documentView = cards
        strip.hasHorizontalScroller = true
        strip.drawsBackground = false
        list.documentView = rows
        list.drawsBackground = false
        list.verticalScroller = SidebarScroller()
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                               object: list.contentView, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { self.notifiedY.append(self.list.contentView.bounds.minY) }
            }
        }
        row.wantsLayer = true
        row.layer?.backgroundColor = NSColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1).cgColor
        rows.addSubview(row)
        cards.addSubview(list)
        content.addSubview(strip)
        let displayed = PlatformWindow(window: window).open(title: "Original Cra sidebar scrolling", maximized: true)
        check(displayed, "open the original nested sidebar scroll views")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(850)) { self.exercise() }
    }

    private func exercise() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd), MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                 MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else {
            check(false, "test on the maximized primary desktop")
            finish()
            return
        }
        // Sample inside its visible red area and immediately after the clip's lower edge.
        _ = UpdateWindow(hwnd)
        if let dc = GetDC(hwnd) {
            let visible = pixel(list.convert(NSPoint(x: 40, y: 140), to: nil), dc: dc)
            let clipped = pixel(strip.convert(NSPoint(x: 40, y: 175), to: nil), dc: dc)
            _ = ReleaseDC(hwnd, dc)
            check(visible & 0xff > 200 && visible >> 8 & 0xff < 50 && clipped == 0x00ffffff,
                  "clip view masks real document pixels outside the viewport")
        }
        let point = list.convert(NSPoint(x: 50, y: 65), to: nil)
        SidebarListScrollView.debugRoutes = (0, 0)
        wheel(hwnd, at: point, message: WM_MOUSEWHEEL, delta: -120)
        let y = list.contentView.bounds.minY
        check(y > 0 && strip.contentView.bounds.minX == 0 && SidebarListScrollView.debugRoutes.own == 1 &&
              notifiedY.contains(y) && list.documentVisibleRect.minY == y,
              "native vertical wheel scrolls the original tab list and emits its bounds notification")
        wheel(hwnd, at: point, message: WM_MOUSEHWHEEL, delta: 120)
        check(strip.contentView.bounds.minX > 0 && list.contentView.bounds.minY == y &&
              SidebarListScrollView.debugRoutes.up == 1,
              "native horizontal wheel bubbles through the original tab list to the Library strip")

        strip.contentView.scroll(to: .zero)
        list.contentView.scroll(to: NSPoint(x: -100, y: 9999))
        check(list.contentView.bounds.origin == NSPoint(x: 0, y: 420) && list.verticalScroller?.doubleValue == 1,
              "programmatic scroll clamps at the real document end and updates the native scroller")
        let revealed = rows.scrollToVisible(NSRect(x: 20, y: 40, width: 50, height: 35))
        check(revealed && list.contentView.bounds.minY == 40,
              "the original nested document reveals an offscreen row within its clip")

        list.contentView.scroll(to: .zero)
        if let scroller = list.verticalScroller {
            let knob = scroller.rect(for: .knob)
            let first = scroller.convert(NSPoint(x: knob.midX, y: knob.midY), to: nil)
            let end = scroller.convert(NSPoint(x: knob.midX, y: knob.midY + 50), to: nil)
            _ = SendMessageW(hwnd, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), clientPoint(first))
            _ = SendMessageW(hwnd, UINT(WM_MOUSEMOVE), WPARAM(MK_LBUTTON), clientPoint(end))
            _ = SendMessageW(hwnd, UINT(WM_LBUTTONUP), 0, clientPoint(end))
            check(list.contentView.bounds.minY > 0 && scroller.doubleValue > 0,
                  "native pointer drags the original sidebar scroller and moves its document")
        }
        rows.frame.size.height = 110
        window.layoutIfNeeded()
        check(list.contentView.bounds.origin == .zero && list.verticalScroller?.isHidden == true,
              "shrinking the document clamps its viewport and hides the redundant scroller")
        finish()
    }

    private func pixel(_ point: NSPoint, dc: HDC) -> COLORREF {
        let scale = window.backingScaleFactor
        return GetPixel(dc, Int32((point.x * scale).rounded()), Int32(((window.frame.height - point.y) * scale).rounded()))
    }

    private func clientPoint(_ point: NSPoint) -> LPARAM {
        let scale = window.backingScaleFactor
        let x = Int16(clamping: Int((point.x * scale).rounded()))
        let y = Int16(clamping: Int(((window.frame.height - point.y) * scale).rounded()))
        return LPARAM(UInt32(UInt16(bitPattern: x)) | (UInt32(UInt16(bitPattern: y)) << 16))
    }

    private func wheel(_ hwnd: HWND, at point: NSPoint, message: Int32, delta: Int16) {
        let scale = window.backingScaleFactor
        var p = POINT(x: Int32((point.x * scale).rounded()), y: Int32(((window.frame.height - point.y) * scale).rounded()))
        guard ClientToScreen(hwnd, &p) else { return }
        let packed = UInt32(UInt16(truncatingIfNeeded: p.x)) | UInt32(UInt16(truncatingIfNeeded: p.y)) << 16
        _ = SendMessageW(hwnd, UINT(message), WPARAM(UInt32(UInt16(bitPattern: delta)) << 16), LPARAM(packed))
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        let success = results.count == 8 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = SidebarScrollChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
