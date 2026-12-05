import AppKit
import CraCore

/// The command model operations used by the editor, independent of how the
/// palette builds or renders its suggestion list.
@MainActor
protocol CommandTextEditingModel: AnyObject {
    var placeholder: String { get }
    var query: String { get }
    var fieldText: String { get }
    var fieldTextVersion: Int { get }
    var fieldTextSelected: Bool { get }
    var previewText: String? { get }
    var previewVersion: Int { get }
    var allowCompletion: Bool { get }
    var inlineCompletion: String? { get }
    var completionTargetsOpenTab: Bool { get }
    var isScoped: Bool { get }

    func update(query: String, allowCompletion: Bool)
    func enterScope() -> Bool
    func enterScopeBySpace(before: String, after: String, typed: Bool) -> Bool
    func leaveScope()
    func cancelScope()
    func moveSelection(by delta: Int)
    func commit()
    func commitInstantLinks()
    func commitInBackground()
    func commitInSplit()
    func close()
}

@MainActor
private enum CommandFieldSelector {
    #if os(Windows)
    static let moveDown = Selector("moveDown:")
    static let moveUp = Selector("moveUp:")
    static let insertNewline = Selector("insertNewline:")
    static let insertNewlineIgnoringFieldEditor = Selector("insertNewlineIgnoringFieldEditor:")
    static let cancelOperation = Selector("cancelOperation:")
    static let insertTab = Selector("insertTab:")
    static let moveRight = Selector("moveRight:")
    static let moveToEndOfLine = Selector("moveToEndOfLine:")
    static let deleteBackward = Selector("deleteBackward:")
    #else
    static let moveDown = #selector(NSResponder.moveDown(_:))
    static let moveUp = #selector(NSResponder.moveUp(_:))
    static let insertNewline = #selector(NSResponder.insertNewline(_:))
    static let insertNewlineIgnoringFieldEditor = #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
    static let cancelOperation = #selector(NSResponder.cancelOperation(_:))
    static let insertTab = #selector(NSResponder.insertTab(_:))
    static let moveRight = #selector(NSResponder.moveRight(_:))
    static let moveToEndOfLine = #selector(NSResponder.moveToEndOfLine(_:))
    static let deleteBackward = #selector(NSResponder.deleteBackward(_:))
    #endif
}

/// The command bar's NSTextField with Chrome/Arc-style inline completion: the
/// completed suffix is inserted selected, so typing replaces it and
/// Backspace removes it without re-completing. CommandBarView calls `update`
/// whenever the controller changes.
@MainActor
final class CommandTextField {
    let controller: any CommandTextEditingModel
    let field: NSTextField
    private let coordinator: Coordinator

    init(controller: any CommandTextEditingModel) {
        self.controller = controller
        coordinator = Coordinator(controller: controller)
        field = Self.makeField(controller: controller, coordinator: coordinator)
    }

    /// Arc's address panel (#663) types in 13 pt, the full bar in 18; the developer bar's panel in the bar's own
    /// monospaced 12 pt (#663 follow-up).
    func setCompact(_ compact: Bool, developer: Bool = false) {
        let size: CGFloat = developer ? 12 : compact ? CGFloat(SidebarAddressPanel.fontSize) : 18
        let font: NSFont = developer ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size, weight: .medium)
        guard field.font != font else { return }
        field.font = font
        field.placeholderAttributedString = Self.placeholder(controller.placeholder, size: size)
    }

    func update() {
        Self.update(field, controller: controller, coordinator: coordinator)
        // A completion needs the field's editor, which exists once the field is first responder
        // (made so on the next turn when the bar opens): apply what is pending again then.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Self.update(self.field, controller: self.controller, coordinator: self.coordinator)
        }
    }

    private static func makeField(controller: any CommandTextEditingModel, coordinator: Coordinator) -> NSTextField {
        let field = NSTextField(string: controller.fieldText)
        field.isBordered = false
        field.isBezeled = false
        field.font = .systemFont(ofSize: 18, weight: .medium)
        #if os(Windows)
        field.textColor = .labelColor
        #else
        field.drawsBackground = false
        field.focusRingType = .none
        // Arc's typed text is (230,231,233) on its dark bar.
        field.textColor = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.9, alpha: 1) : .labelColor }
        #endif
        field.placeholderAttributedString = placeholder(controller.placeholder)
        field.delegate = coordinator
        field.lineBreakMode = .byTruncatingTail
        #if os(macOS)
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        #endif
        coordinator.field = field
        coordinator.undo = FieldTypingUndo(field: field) { [weak coordinator] text in coordinator?.restoreTyped(text) }
        return field
    }

    private static func placeholder(_ text: String, size: CGFloat = 18) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium),
            // Arc 1.172.1 live: the placeholder's ink peaks at (163,162,162).
            .foregroundColor: NSColor(white: 0.64, alpha: 1),
        ])
    }

    private static func update(_ field: NSTextField, controller: any CommandTextEditingModel, coordinator coord: Coordinator) {
        // Runs on every keystroke: rebuild the placeholder only when its text changes.
        if field.placeholderAttributedString?.string != controller.placeholder {
            field.placeholderAttributedString = placeholder(controller.placeholder, size: field.font?.pointSize ?? 18)
        }
        if coord.appliedVersion != controller.fieldTextVersion {
            coord.appliedVersion = controller.fieldTextVersion
            // Text the bar put in itself (opening, a completion accepted): typing before it isn't undone into it.
            coord.undo?.reset(text: controller.fieldText)
            coord.suppressChange = true
            field.stringValue = controller.fieldText
            coord.lastTyped = controller.fieldText
            coord.suppressChange = false
            let selected = controller.fieldTextSelected
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
                guard let editor = field.currentEditor() else { return }
                coord.undo?.adopt(editor)
                if selected { editor.selectAllShowingStart() } else { editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0) }
            }
        }
        if coord.appliedPreview != controller.previewVersion {
            coord.appliedPreview = controller.previewVersion
            coord.showPreview(controller.previewText)
        }
        if controller.previewText != nil {
            // Arrowed onto a row; the field shows that row, not a completion.
        } else if let c = controller.inlineCompletion, controller.allowCompletion, coord.pendingCompletion != c {
            coord.applyCompletion(c)
        } else if controller.inlineCompletion == nil {
            coord.pendingCompletion = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let controller: any CommandTextEditingModel
        weak var field: NSTextField?
        var appliedVersion = 0
        var appliedPreview = 0
        var lastTyped = ""
        var suppressChange = false
        var pendingCompletion: String?
        /// ⌘Z for what was typed (#809).
        var undo: FieldTypingUndo?

        init(controller: any CommandTextEditingModel) { self.controller = controller }

        /// An undo or redo brings back `text` as typed: in the field with the caret at its end, listed without a
        /// completion (as after deleting).
        func restoreTyped(_ text: String) {
            guard let field else { return }
            suppressChange = true
            field.stringValue = text
            lastTyped = text
            pendingCompletion = nil
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            suppressChange = false
            controller.update(query: text, allowCompletion: false)
        }

        func applyCompletion(_ completion: String) {
            guard let field, let editor = field.currentEditor() else { return }
            let typed = lastTyped
            guard completion.lowercased().hasPrefix(typed.lowercased()), completion.count > typed.count else { return }
            let remainder = String(completion.dropFirst(typed.count))
            pendingCompletion = completion
            suppressChange = true
            field.stringValue = typed + remainder
            editor.selectedRange = NSRange(location: (typed as NSString).length, length: (remainder as NSString).length)
            suppressChange = false
        }

        /// Show the arrowed-to row's text, or restore what was typed.
        func showPreview(_ text: String?) {
            guard let field else { return }
            undo?.interrupted()
            let shown = text ?? controller.query
            suppressChange = true
            field.stringValue = shown
            lastTyped = shown
            pendingCompletion = nil
            field.currentEditor()?.selectedRange = NSRange(location: (shown as NSString).length, length: 0)
            suppressChange = false
        }

        /// If a completion suffix is selected, Enter means "go there". A completion an open tab
        /// supplies leads the list as its "Switch to Tab" row, and Enter switches to that tab, as
        /// in Arc 1.171 ("youtube" → youtube.com with a pinned YouTube). Asking again for the
        /// completed address put the typed row first and opened the site in a new tab instead
        /// (reported on X, 1 Nov 2026).
        private func acceptSelectedCompletion(_ textView: NSTextView) {
            guard pendingCompletion != nil, textView.selectedRange.length > 0 else { return }
            if controller.inlineCompletion == pendingCompletion, controller.completionTargetsOpenTab { return }
            lastTyped = textView.string
            controller.update(query: textView.string, allowCompletion: false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !suppressChange, let field else { return }
            let text = field.stringValue
            let deleting = text.count < lastTyped.count || (pendingCompletion != nil && text == lastTyped)
            // Space typed (not pasted) after a keyword scopes the bar to its engine (#944).
            let typedSpace = NSApp.currentEvent.map { $0.type == .keyDown && $0.charactersIgnoringModifiers == " " } ?? false
            if controller.enterScopeBySpace(before: lastTyped, after: text, typed: typedSpace) {
                pendingCompletion = nil
                return
            }
            undo?.adopt(field.currentEditor())
            undo?.typed(from: lastTyped, to: text)
            lastTyped = text
            pendingCompletion = nil
            controller.update(query: text, allowCompletion: !deleting)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // ⌃J and ⌃K move the selection, as in Arc (#1102): the field would delete to the end of the line on ⌃K
            // (deleteToEndOfParagraph:) and do nothing on ⌃J (noop:).
            if let e = NSApp.currentEvent, e.type == .keyDown,
               let step = CommandBarSelectionKeys.step(character: e.charactersIgnoringModifiers,
                                                       controlOnly: e.modifierFlags.intersection([.control, .command, .option, .shift]) == .control) {
                controller.moveSelection(by: step)
                return true
            }
            switch selector {
            case CommandFieldSelector.moveDown:
                controller.moveSelection(by: 1); return true
            case CommandFieldSelector.moveUp:
                controller.moveSelection(by: -1); return true
            case CommandFieldSelector.insertNewline:
                acceptSelectedCompletion(textView)
                // Shift-Return: Instant Links on a search row; Return everywhere else.
                if NSApp.currentEvent.map({ $0.type == .keyDown && $0.modifierFlags.intersection([.shift, .control, .option, .command]) == .shift }) == true {
                    controller.commitInstantLinks()
                } else {
                    controller.commit()
                }
                return true
            // The key bindings have nothing for ⌘Return, so the field editor sends noop:, never
            // insertNewline: (GitHub #85).
            case Selector(("noop:")) where NSApp.currentEvent.map { $0.type == .keyDown && KeyChord.isCommandReturn(keyCode: $0.keyCode, modifiers: $0.modifierFlags.rawValue) } == true:
                acceptSelectedCompletion(textView)
                controller.commitInBackground()
                return true
            // ⌥Return, which a field editor reads as a line break.
            case CommandFieldSelector.insertNewlineIgnoringFieldEditor:
                acceptSelectedCompletion(textView)
                controller.commitInSplit()
                return true
            case CommandFieldSelector.cancelOperation:
                if controller.isScoped { controller.cancelScope() } else { controller.close() }
                return true
            case CommandFieldSelector.insertTab where controller.enterScope():
                return true
            case CommandFieldSelector.insertTab, CommandFieldSelector.moveRight, CommandFieldSelector.moveToEndOfLine:
                if pendingCompletion != nil, textView.selectedRange.length > 0 {
                    let text = textView.string
                    textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                    lastTyped = text
                    pendingCompletion = nil
                    controller.update(query: text, allowCompletion: false)
                    return true
                }
                return selector == CommandFieldSelector.insertTab
            case CommandFieldSelector.deleteBackward:
                if controller.isScoped, textView.string.isEmpty {
                    controller.leaveScope()
                    return true
                }
                if pendingCompletion != nil, textView.selectedRange.length > 0 {
                    // Remove the suggestion, keep what was typed.
                    let typed = lastTyped
                    pendingCompletion = nil
                    suppressChange = true
                    textView.string = typed
                    textView.setSelectedRange(NSRange(location: (typed as NSString).length, length: 0))
                    suppressChange = false
                    controller.update(query: typed, allowCompletion: false)
                    return true
                }
                return false
            default:
                return false
            }
        }
    }
}
