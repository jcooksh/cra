import AppKit
import Foundation
import FrameworkTestSupport
import MenuInteractionSupport

@MainActor
private func run(result: URL?) -> Bool {
    let window = NSWindow()
    let content = NSView(frame: .zero)
    let anchor = NSView(frame: NSRect(x: 160, y: 120, width: 80, height: 60))
    window.contentView = content
    content.addSubview(anchor)
    let native = PlatformWindow(window: window)
    let startup = ProcessInfo.processInfo.systemUptime
    var succeeded = false
    var called: [String] = []
    var actions = SiteControlCenterActions()
    actions.clearCache = { called.append("clear cache") }
    actions.siteSettings = { called.append("site settings") }
    let menu = SiteControlCenterMenu.makeMenu(actions)

    func finish(_ message: String) {
        var lines = [message]
        if succeeded { lines.append("PASS framework integration finished") }
        let text = lines.joined(separator: "\n") + "\n"
        print(text, terminator: "")
        do {
            if let result { try text.write(to: result, atomically: true, encoding: .utf8) }
        } catch {
            print("FAIL saving receipt: \(error)")
            succeeded = false
        }
        native.close()
    }

    native.didResize = { size in anchor.frame.origin.y = size.height - 140 }
    native.didTick = {
        guard let handle = native.handle else { return }
        guard testIsForeground(handle) != 0, testWindowIsVisibleOnPrimary(handle) != 0 else {
            if ProcessInfo.processInfo.systemUptime - startup > 12 {
                finish("FAIL popup owner must be maximized, foreground, and on the primary monitor")
            }
            return
        }
        native.setTimer(milliseconds: 0)
        let location = NSPoint(x: 20, y: 40)
        let point = anchor.convert(location, to: nil)
        let x = Int32((point.x * native.scale).rounded())
        let y = Int32(((native.size.height - point.y) * native.scale).rounded())
        // Test Escape, then reopen the same menu and click the original All Site Settings row.
        for row: Int32 in [-1, 10] {
            guard testMenuBegin(handle, row, x, y) != 0 else {
                finish("FAIL installing native menu probe")
                return
            }
            let selected = menu.popUp(positioning: nil, at: location, in: anchor)
            let proof = testMenuEnd(handle)
            let expectedSeparators: UInt32 = (1 << 3) | (1 << 6) | (1 << 9)
            guard proof.count == 11, proof.separators == expectedSeparators,
                  proof.disabledRows & ~expectedSeparators == 1 << 5, proof.unicodeTitle != 0,
                  proof.visible != 0, proof.anchorMatches != 0, proof.destroyed != 0, proof.sentInput != 0,
                  selected == (row >= 0), called == (row < 0 ? [] : ["site settings"]) else {
                finish("FAIL native popup row \(row), returned \(selected), callbacks \(called), receipt \(proof)")
                return
            }
        }
        succeeded = true
        finish("PASS native Site Control Center More menu on the foreground primary display\n"
            + "PASS original Unicode rows, separators, disabled New Boost, and view anchor\n"
            + "PASS Escape dispatched nothing, reopening and clicking All Site Settings dispatched once\n"
            + "PASS both Win32 menu handles destroyed after tracking")
    }
    guard native.open(title: "Cra Site Control Center More menu", maximized: true) else { return false }
    native.setTimer(milliseconds: 250)
    return PlatformWindow.run() == 0 && succeeded
}

let arguments = CommandLine.arguments
let result = arguments.firstIndex(of: "--result").flatMap { index in
    arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1]) : nil
}
if arguments.contains("--result") && result == nil { exit(1) }
exit(MainActor.assumeIsolated { run(result: result) } ? 0 : 1)
