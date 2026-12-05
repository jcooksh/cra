import AppKit
import CraControls
import Foundation
import SwiftUI
import WinSDK

@MainActor
private final class DialogTextChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 150, y: 90, width: 560, height: 285),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let pinned = NSHostingView(rootView: AnyView(DialogExplanation.pinnedURL(color: .white)))
    private let profile = NSHostingView(rootView: AnyView(DialogExplanation.profileSpaces(color: .white)))
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra original dialog text"
        window.backgroundColor = .black
        pinned.frame = NSRect(x: 25, y: 198, width: 304, height: 35)
        profile.frame = NSRect(x: 25, y: 68, width: 376, height: 100)
        window.contentView?.addSubview(pinned)
        window.contentView?.addSubview(profile)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) { self.verify() }
    }

    private func verify() {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), let dc = GetDC(hwnd) else {
            expect(false, "the test owns its physical HWND")
            finish()
            return
        }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        var client = RECT()
        _ = GetClientRect(hwnd, &client)
        func lines(_ view: NSView) -> [Int] {
            _ = UpdateWindow(hwnd)
            let frame = view.convert(view.bounds, to: nil)
            return inkRows(dc, x: Int32((frame.minX * scale).rounded()),
                           y: client.bottom - Int32((frame.maxY * scale).rounded()),
                           width: Int32((frame.width * scale).rounded()), height: Int32((frame.height * scale).rounded()))
        }
        let pinnedRows = lines(pinned)
        let profileRows = lines(profile)
        expect(pinnedRows.count == 2 && profileRows.count >= 3,
               "the original pinned URL and profile paragraphs wrap on the foreground window (\(pinnedRows), \(profileRows))")

        profile.rootView = AnyView(DialogExplanation.profileSpaces(color: .white).lineLimit(1))
        profile.layoutSubtreeIfNeeded()
        let capped = lines(profile)
        expect(capped.count == 1, "a surrounding one-line limit clips the original profile paragraph to one painted line (\(capped))")
        profile.rootView = AnyView(DialogExplanation.profileSpaces(color: .white).lineLimit(nil).lineLimit(1))
        profile.layoutSubtreeIfNeeded()
        let reset = lines(profile)
        expect(reset == profileRows, "an inner nil limit restores the exact original wrapping during a repeated mount (\(reset))")

        for scale in [1.0, 1.25, 2.0] { verifySpacing(scale) }
        finish()
    }

    private func verifySpacing(_ scale: Double) {
        guard let screen = GetDC(nil), let dc = CreateCompatibleDC(screen) else {
            expect(false, "the GDI measurement test creates its bitmap")
            return
        }
        defer { _ = DeleteDC(dc); _ = ReleaseDC(nil, screen) }
        let width: Int32 = 290, height: Int32 = 152
        guard let bitmap = CreateCompatibleBitmap(screen, width, height), let old = SelectObject(dc, bitmap) else {
            expect(false, "the GDI measurement test selects its bitmap")
            return
        }
        defer { _ = SelectObject(dc, old); _ = DeleteObject(bitmap) }
        guard let brush = CreateSolidBrush(0) else {
            expect(false, "the GDI measurement test creates its paint brush")
            return
        }
        defer { _ = DeleteObject(brush) }
        let text = Array("First line\r\nSecond line\nThird line".utf16) + [0]
        let frame = CraControlRect(x: 0, y: 0, width: width, height: height)
        var style = CraParagraphStyle(fontSize: 14, width: Double(width) / scale, spacing: 0,
                                      weight: 400, monospaced: 0, lineLimit: 0)
        func metrics(_ style: CraParagraphStyle) -> (CraParagraphSize, [Int]) {
            var rect = RECT(left: 0, top: 0, right: width, bottom: height)
            _ = FillRect(dc, &rect, brush)
            return text.withUnsafeBufferPointer {
                craPaintParagraph(UnsafeMutableRawPointer(dc), frame, frame, $0.baseAddress, style, scale, 0xFFFFFF, 0)
                return (craMeasureParagraph($0.baseAddress, style), inkRows(dc, x: 0, y: 0, width: width, height: height))
            }
        }
        let regular = metrics(style)
        style.spacing = 4
        let spaced = metrics(style)
        style.lineLimit = 2
        let capped = metrics(style)
        let repeated = metrics(style)
        let gap = (spaced.1.last ?? 0) - (regular.1.last ?? 0)
        expect(regular.0.lines == 3 && spaced.0.lines == 3 && capped.0.lines == 2 &&
               regular.1.count == 3 && spaced.1.count == 3 && capped.1.count == 2 &&
               abs(spaced.0.height - regular.0.height - 8) < 0.01 &&
               abs(Double(gap) - 8 * scale) <= 1 && capped.1 == repeated.1 && capped.0.height == repeated.0.height,
               "native measurement matches painted spacing and line limits at \(scale)× (\(regular.1), \(spaced.1), \(capped.1))")
    }

    private func inkRows(_ dc: HDC, x: Int32, y: Int32, width: Int32, height: Int32) -> [Int] {
        guard width > 0, height > 0, let capture = CreateCompatibleDC(dc) else { return [] }
        defer { _ = DeleteDC(capture) }
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = width
        info.bmiHeader.biHeight = -height
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var address: UnsafeMutableRawPointer?
        guard let bitmap = CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &address, nil, 0),
              let address else { return [] }
        defer { _ = DeleteObject(bitmap) }
        guard let previous = SelectObject(capture, bitmap) else { return [] }
        defer { _ = SelectObject(capture, previous) }
        guard BitBlt(capture, 0, 0, width, height, dc, x, y, DWORD(SRCCOPY)) else { return [] }
        _ = GdiFlush()
        let pixels = address.assumingMemoryBound(to: UInt32.self)
        let stride = Int(width)
        var starts: [Int] = []
        var inside = false
        for row in 0..<Int(height) {
            let ink = (0..<stride).contains { pixels[row * stride + $0] & 255 > 120 }
            if ink && !inside { starts.append(row) }
            inside = ink
        }
        return starts
    }

    private func expect(_ result: Bool, _ description: String) {
        results.append((result ? "PASS " : "FAIL ") + description)
    }

    private func finish() {
        let passed = results.count == 6 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { results.append("PASS framework integration finished") }
        let text = results.joined(separator: "\n") + "\n"
        print(text)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        window.close()
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = DialogTextChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
