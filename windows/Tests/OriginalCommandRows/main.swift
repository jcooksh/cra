import AppKit
import Dispatch
import Foundation
import WinSDK

@MainActor
final class CommandRowChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let history = Suggestion(id: "visited", kind: .history, title: "Saved docs", subtitle: "", url: "https://docs.example.invalid",
                                     symbol: "globe", trailing: nil, score: 1)
    private let tabID = Foundation.UUID()
    private let historyRow = CommandBarRowView()
    private let tabRow = CommandBarRowView()
    private let highlight = NSColor(red: 0.1, green: 0.25, blue: 0.55, alpha: 1)
    private var results: [String] = []
    private var rowActions: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let content = window.contentView else { finish(); return }
        historyRow.frame = NSRect(x: 35, y: 200, width: 380, height: 46)
        tabRow.frame = NSRect(x: 35, y: 146, width: 380, height: 46)
        content.addSubview(historyRow)
        content.addSubview(tabRow)
        historyRow.onClick = { [weak self] in self?.chooseHistory() }
        historyRow.onDelete = { [weak self] in self?.rowActions.append("delete visited") }
        tabRow.onClick = { [weak self] in self?.rowActions.append("switch tab") }
        historyRow.show(history, icon: nil, selected: false, highlight: highlight, otherSpace: nil, dark: false, deletable: true)
        tabRow.show(Suggestion(id: "tab", kind: .switchToTab(tabID), title: "Open article", subtitle: "",
                               url: "https://docs.example.invalid/article", symbol: nil, trailing: nil, score: 1),
                    icon: nil, selected: false, highlight: highlight, otherSpace: "Work", dark: false)
        let opened = PlatformWindow(window: window).open(title: "Original Cra Command suggestion rows", maximized: true)
        check(opened, "show original native Command rows")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(850)) { self.exercise() }
    }

    private func exercise() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              let title = historyRow.subviews.compactMap({ $0 as? NSTextField })
                .first(where: { $0.stringValue == "Saved docs — docs.example.invalid" }) else {
            check(false, "render the original combined title and display URL on primary")
            finish()
            return
        }
        let value = title.attributedStringValue
        let titleEnd = "Saved docs".utf16.count
        let titleColor = value.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let detailColor = value.attribute(.foregroundColor, at: titleEnd, effectiveRange: nil) as? NSColor
        check(titleColor?.alpha == 0.85 && detailColor?.alpha == 0.40 &&
              title.fittingSize.width == value.size().width && title.frame.height == title.fittingSize.height,
              "original native row measures the two differently styled text runs at one baseline")
        let split = value.attributedSubstring(from: NSRange(location: 0, length: titleEnd)).size().width
        let titleRect = title.convert(title.bounds, to: nil)
        let titlePixels = grayCount(in: CGRect(x: titleRect.minX, y: titleRect.minY, width: split - 2, height: titleRect.height),
                                    color: 38, hwnd: hwnd)
        let urlPixels = grayCount(in: CGRect(x: titleRect.minX + split + 4, y: titleRect.minY, width: titleRect.width - split - 4,
                                             height: titleRect.height), color: 153, hwnd: hwnd)
        check(titlePixels > 0 && urlPixels > 0, "native window pixels contain both the darker headline and secondary URL")
        click(historyRow.convert(NSPoint(x: 90, y: 24), to: nil), hwnd: hwnd)
        window.layoutIfNeeded()
        let point = window.convertPoint(fromScreen: historyRow.deletePoint ?? .zero)
        check(rowActions == ["open https://docs.example.invalid"] && historyRow.deletePoint != nil,
              "native row click selects the original suggestion and reveals its Delete tile")
        click(point, hwnd: hwnd)
        click(tabRow.convert(NSPoint(x: 100, y: 24), to: nil), hwnd: hwnd)
        check(rowActions == ["open https://docs.example.invalid", "delete visited", "switch tab"],
              "clicks on the original Delete tile and switch-tab row take their separate paths")
        finish()
    }

    private func chooseHistory() {
        rowActions.append("open " + (history.url ?? ""))
        historyRow.show(history, icon: nil, selected: true, highlight: highlight, otherSpace: nil, dark: false, deletable: true)
    }

    private func click(_ point: NSPoint, hwnd: HWND) {
        let x = Int16(clamping: Int((point.x * window.backingScaleFactor).rounded()))
        let y = Int16(clamping: Int(((window.frame.height - point.y) * window.backingScaleFactor).rounded()))
        let location = LPARAM(UInt32(UInt16(bitPattern: x)) | (UInt32(UInt16(bitPattern: y)) << 16))
        _ = SendMessageW(hwnd, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), location)
        _ = SendMessageW(hwnd, UINT(WM_LBUTTONUP), 0, location)
    }

    private func grayCount(in rect: NSRect, color: UInt32, hwnd: HWND) -> Int {
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return 0 }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        let desired = color | color << 8 | color << 16
        let x = Int32((rect.minX * scale).rounded(.up))
        let y = Int32(((window.frame.height - rect.maxY) * scale).rounded(.up))
        let width = Int32((rect.width * scale).rounded(.down))
        let height = Int32((rect.height * scale).rounded(.down))
        guard width > 0, height > 0 else { return 0 }
        var count = 0
        for row in 0..<height {
            for column in 0..<width where GetPixel(dc, x + column, y + row) == desired { count += 1 }
        }
        return count
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let success = results.count == 5 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = CommandRowChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
