import Foundation

@MainActor public final class NSAlert: NSObject {
    public var messageText = ""
    public var informativeText = ""
    public var accessoryView: NSView?

    private lazy var defaultButton = makeButton("OK", key: "\r")
    private var customButtons: [NSButton] = []
    public var buttons: [NSButton] { customButtons.isEmpty ? [defaultButton] : customButtons }

    private let panel = AlertPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    private var presenting = false

    public var window: NSWindow {
        if !presenting { layout() }
        return panel
    }

    @discardableResult public func addButton(withTitle title: String) -> NSButton {
        let button: NSButton
        switch title {
        case "Cancel":
            button = makeButton(title, key: "\u{1b}")
        case "Don’t Save", "Don't Save":
            button = makeButton(title, key: "d", modifiers: .command)
        default:
            button = makeButton(title, key: customButtons.isEmpty ? "\r" : "")
        }
        customButtons.append(button)
        return button
    }

    public func runModal() -> NSApplication.ModalResponse {
        guard !presenting else { return .abort }
        layout()
        presenting = true
        let app = NSApplication.shared
        let screen = app.keyWindow?.screen ?? NSScreen.main
        if let screen {
            let work = screen.visibleFrame
            panel.setFrame(NSRect(x: work.midX - panel.frame.width / 2, y: work.midY - panel.frame.height / 2,
                                  width: panel.frame.width, height: panel.frame.height),
                           display: false, on: screen)
        }
        let result = app.runModal(for: panel)
        finishPresentation()
        return result
    }

    public func beginSheetModal(for owner: NSWindow,
                                completionHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) {
        guard !presenting else {
            completionHandler?(.abort)
            return
        }
        layout()
        presenting = true
        owner.beginSheet(panel) { response in
            self.finishPresentation()
            completionHandler?(response)
        }
    }

    public func layout() {
        let content = panel.contentView ?? NSView()
        let header = textLabel(messageText, font: .systemFont(ofSize: 16, weight: .semibold))
        let detail = textLabel(informativeText, font: .systemFont(ofSize: 13))
        let controls = buttons
        let sizes = controls.map {
            NSSize(width: max(82, $0.fittingSize.width), height: max(28, $0.fittingSize.height))
        }
        let spacing: CGFloat = 8
        let padding: CGFloat = 20
        let rowWidth = sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(sizes.count - 1)
        var accessorySize = accessoryView?.frame.size ?? .zero
        if accessorySize == .zero, let accessoryView { accessorySize = accessoryView.fittingSize }
        let width = max(296, rowWidth, accessorySize.width, min(424, max(header.fittingSize.width, detail.fittingSize.width)))

        var y = padding
        let rowHeight = sizes.map(\.height).max() ?? 28
        var right = padding + width
        for (button, size) in zip(controls, sizes) {
            right -= size.width
            button.frame = NSRect(x: right, y: y + (rowHeight - size.height) / 2, width: size.width, height: size.height)
            right -= spacing
        }
        y += rowHeight
        if let accessoryView {
            y += 16
            accessoryView.frame = NSRect(x: padding, y: y, width: accessorySize.width, height: accessorySize.height)
            y += accessorySize.height
        }
        for label in [detail, header] where !label.stringValue.isEmpty {
            y += label === header && !informativeText.isEmpty ? spacing : 16
            let height = label.fittingSize(proposedWidth: width).height
            label.frame = NSRect(x: padding, y: y, width: width, height: height)
            y += height
        }

        let views = [header, detail].filter { !$0.stringValue.isEmpty }.map { $0 as NSView }
            + [accessoryView].compactMap { $0 } + controls.reversed().map { $0 as NSView }
        // Keep the existing accessory and buttons mounted so callers retain their editor and focus.
        for view in content.subviews where !views.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in views where view.superview !== content { content.addSubview(view) }
        panel.fallbackFirstResponder = accessoryView?.acceptsFirstResponder == true ? accessoryView : controls.first
        panel.title = messageText
        if panel.contentView !== content { panel.contentView = content }
        let size = NSSize(width: width + padding * 2, height: y + padding)
        if panel.frame.size != size { panel.setContentSize(size) }
    }

    private func textLabel(_ text: String, font: NSFont) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.lineBreakMode = .byWordWrapping
        return label
    }

    private func makeButton(_ title: String, key: String, modifiers: NSEvent.ModifierFlags = []) -> NSButton {
        let button = NSButton(title: title, target: self, action: Selector(NSAlert.self, sender: NSButton.self) { alert, sender in
            MainActor.assumeIsolated { alert.choose(sender) }
        })
        button.keyEquivalent = key
        button.keyEquivalentModifierMask = modifiers
        return button
    }

    private func choose(_ button: NSButton) {
        guard presenting, panel.isVisible, let index = buttons.firstIndex(where: { $0 === button }) else { return }
        let response = NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
        if let owner = panel.sheetParent { owner.endSheet(panel, returnCode: response) }
        else if NSApplication.shared.modalWindow === panel { NSApplication.shared.stopModal(withCode: response) }
    }

    private func finishPresentation() {
        _ = panel.makeFirstResponder(nil)
        if !panel.closingAttachment { panel.platformHost?.closeSynchronously() }
        presenting = false
    }
}

private final class AlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    weak var fallbackFirstResponder: NSView?

    override init(contentRect: NSRect, styleMask: StyleMask, backing: NSBackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        backgroundColor = .windowBackgroundColor
        hasShadow = true
    }

    @MainActor override var firstResponderOnInitialActivation: NSResponder? {
        initialFirstResponder ?? fallbackFirstResponder
    }
}
