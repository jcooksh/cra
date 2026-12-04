import AppKit
import Foundation

private struct InfoBarCheckFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class InfoBarChecks {
    private let topInset: CGFloat
    let strip = InfoBarStrip(frame: .zero)
    private(set) var actions: [(Int, String)] = []

    init(topInset: CGFloat = 310) {
        self.topInset = topInset
        strip.onAction = { [weak self] id, action in self?.actions.append((id, action)) }
        strip.show([
            PageInfoBar(id: 41, message: "An extension started debugging this browser.",
                        ok: "Continue", cancel: "Stop", link: "Details"),
            PageInfoBar(id: 42, message: "A second page notification.", ok: "Allow")
        ])
    }

    func install(in root: NSView) {
        root.addSubview(strip)
    }

    func place(in size: NSSize) {
        strip.frame = NSRect(x: 20, y: max(0, size.height - topInset - strip.height),
                             width: max(0, size.width - 40), height: strip.height)
        strip.layoutSubtreeIfNeeded()
    }

    private func button(row: Int, title: String) throws -> NSButton {
        let buttons = strip.subviews[row].subviews.compactMap { $0 as? NSButton }
        guard let button = buttons.first(where: { $0.title == title }) else {
            throw InfoBarCheckFailure(message: "Original InfoBarStrip did not lay out button '\(title)' in row \(row)")
        }
        return button
    }

    /// Uses the views actually placed by the upstream strip, in window coordinates.
    func paintedFrames() -> (message: NSRect, button: NSRect, close: NSRect)? {
        guard let row = strip.subviews.first,
              let message = row.subviews.first(where: { $0.identifier?.rawValue == "message" }),
              let control = row.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.title == "Continue" }),
              let close = row.subviews.first(where: { $0.identifier?.rawValue == "close" }) else { return nil }
        return (message.convert(message.bounds, to: nil), control.convert(control.bounds, to: nil),
                close.convert(close.bounds, to: nil))
    }

    func showCompletion() {
        strip.show(strip.bars + [PageInfoBar(id: 43, message: "PASS: InfoBar drawing and all five button actions verified.",
                                              closeable: false)])
    }

    @discardableResult
    func verify(in window: NSWindow, send: (Bool, NSPoint) -> Void) throws -> [String] {
        guard strip.height == 80 && strip.subviews.count == 2 else {
            throw InfoBarCheckFailure(message: "Original InfoBarStrip did not lay out two 40-point bars")
        }
        func center(of button: NSButton) -> NSPoint {
            button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        }
        func press(row: Int, title: String) throws {
            let point = center(of: try button(row: row, title: title))
            send(true, point)
            send(false, point)
        }

        let stop = center(of: try button(row: 0, title: "Stop"))
        send(true, stop)
        send(false, NSPoint(x: 4, y: 4))
        send(true, stop)
        window.resetPointer()
        guard actions.isEmpty else {
            throw InfoBarCheckFailure(message: "Releasing outside or losing capture activated an InfoBar action")
        }

        try press(row: 0, title: "Details")
        try press(row: 0, title: "Continue")
        try press(row: 0, title: "Stop")
        try press(row: 0, title: "")
        try press(row: 1, title: "Allow")
        let completed = actions.map { "\($0.0):\($0.1)" }
        guard completed == ["41:link", "41:ok", "41:cancel", "41:close", "42:ok"] else {
            throw InfoBarCheckFailure(message: "Original InfoBarStrip callbacks differ: \(completed)")
        }
        return completed
    }
}
