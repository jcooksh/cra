import Foundation
import WinHost
import WinSDK

public extension NSAttributedString.Key {
    static let font = Self("NSFont")
    static let foregroundColor = Self("NSColor")
    static let backgroundColor = Self("NSBackgroundColor")
}

@MainActor
public protocol NSTextFieldDelegate: AnyObject {
    func controlTextDidBeginEditing(_ notification: Notification)
    func controlTextDidEndEditing(_ notification: Notification)
    func controlTextDidChange(_ notification: Notification)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
}

public extension NSTextFieldDelegate {
    func controlTextDidBeginEditing(_ notification: Notification) {}
    func controlTextDidEndEditing(_ notification: Notification) {}
    func controlTextDidChange(_ notification: Notification) {}
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { false }
}

@MainActor
public protocol NSTextViewDelegate: AnyObject {
    func textDidBeginEditing(_ notification: Notification)
    func textDidEndEditing(_ notification: Notification)
    func textDidChange(_ notification: Notification)
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool
}

public extension NSTextViewDelegate {
    func textDidBeginEditing(_ notification: Notification) {}
    func textDidEndEditing(_ notification: Notification) {}
    func textDidChange(_ notification: Notification) {}
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool { false }
}

public final class NSTextContainer: NSObject {
    public var containerSize: NSSize
    public var widthTracksTextView = false
    public var heightTracksTextView = false
    public var lineFragmentPadding: CGFloat = 5

    public init(size: NSSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)) {
        containerSize = size
        super.init()
    }
}

public typealias NSText = NSTextView

public protocol NSTextInputClient: AnyObject {
    func selectedRange() -> NSRange
    func hasMarkedText() -> Bool
}

public extension NSTextInputClient where Self: NSTextView {
    func selectedRange() -> NSRange { selectedRange }
    func hasMarkedText() -> Bool { craTextEditHasMarkedText(field?.nativeEditor?.handle) != 0 }
}

open class NSTextView: NSView, NSTextInputClient {
    weak var field: NSTextField?
    private weak var customDelegate: AnyObject?
    public var delegate: AnyObject? {
        get { customDelegate ?? field }
        set { customDelegate = newValue }
    }
    public var allowsUndo = true
    public var minSize: NSSize = .zero
    public var maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    public var isVerticallyResizable = true
    public var isHorizontallyResizable = false
    public var textContainer: NSTextContainer? = NSTextContainer()
    public var font: NSFont?
    public var isAutomaticQuoteSubstitutionEnabled = true
    public var isAutomaticDashSubstitutionEnabled = true
    public var isAutomaticSpellingCorrectionEnabled = true
    public var isAutomaticTextReplacementEnabled = true
    public var isRichText = true
    public var isEditable = true
    public var isSelectable = true
    open override var mouseDownCanMoveWindow: Bool { false }
    public var drawsBackground = true
    public var backgroundColor: NSColor = .windowBackgroundColor
    public var textColor: NSColor?
    public var textContainerInset: NSSize = .zero
    public var selectedTextAttributes: [NSAttributedString.Key: Any] = [
        .backgroundColor: NSColor.selectedTextBackgroundColor, .foregroundColor: NSColor.selectedTextColor
    ] { didSet { field?.nativeEditor?.updateSelectionColors() } }
    public var insertionPointColor: NSColor = .textColor {
        didSet { field?.nativeEditor?.updateSelectionColors() }
    }

    private var standaloneText = ""
    public var string: String {
        get { field?.stringValue ?? standaloneText }
        set {
            if let field { field.stringValue = newValue }
            else { standaloneText = newValue }
        }
    }

    private var standaloneSelection = NSRange(location: 0, length: 0)
    public var selectedRange: NSRange {
        get { field?.nativeEditor?.selection ?? standaloneSelection }
        set {
            if let editor = field?.nativeEditor { editor.selection = newValue }
            else { standaloneSelection = newValue }
        }
    }

    public func setSelectedRange(_ range: NSRange) { selectedRange = range }
    open override func selectAll(_ sender: Any?) {
        selectedRange = NSRange(location: 0, length: string.utf16.count)
    }

    open override func insertNewline(_ sender: Any?) {
        insertNewlineIgnoringFieldEditor(sender)
    }

    open override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        let range = selectedRange
        let ns = string as NSString
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        string = ns.replacingCharacters(in: clamped, with: "\n")
        selectedRange = NSRange(location: clamped.location + 1, length: 0)
    }

    public func selectAllAtStart() { field?.nativeEditor?.selectAllAtStart() }

    @MainActor open override func acceptsAction(named name: String) -> Bool {
        guard let field, let editor = field.nativeEditor, editor.hasFocus else { return false }
        switch name {
        case "copy:": return editor.selection.length > 0
        case "selectAll:": return !field.stringValue.isEmpty
        case "cut:", "delete:": return field.isEditable && editor.selection.length > 0
        case "paste:", "pasteAsPlainText:": return field.isEditable && IsClipboardFormatAvailable(UINT(CF_UNICODETEXT))
        case "undo:": return field.window?.undoManager?.canUndo == true
        case "redo:": return field.window?.undoManager?.canRedo == true
        default: return false
        }
    }

    @MainActor open override func performAction(named name: String, sender: AnyObject?) -> Bool {
        guard acceptsAction(named: name), let field, let editor = field.nativeEditor else { return false }
        switch name {
        case "copy:": return craTextEditCommand(editor.handle, CraEditCopy) != 0
        case "cut:": return craTextEditCommand(editor.handle, CraEditCut) != 0
        case "paste:", "pasteAsPlainText:": return craTextEditCommand(editor.handle, CraEditPaste) != 0
        case "delete:": return craTextEditCommand(editor.handle, CraEditDelete) != 0
        case "selectAll:": return craTextEditCommand(editor.handle, CraEditSelectAll) != 0
        case "undo:": field.window?.undoManager?.undo()
        case "redo:": field.window?.undoManager?.redo()
        default: return false
        }
        return true
    }

    @MainActor open override var nextResponder: NSResponder? { field }
}

final class NativeTextFieldEditor {
    struct Mode: Equatable {
        let multiline: Bool
        let scrollable: Bool
    }

    let mode: Mode
    private weak var field: NSTextField?
    private(set) var handle: OpaquePointer?
    let parent: UnsafeMutableRawPointer
    let textView = NSTextView()
    var receivingText = false
    private(set) var isPlaced = false
    private var placement: (frame: NSRect, clip: NSRect, scale: CGFloat, height: CGFloat)?
    private var optionScale: CGFloat = 0

    init?(field: NSTextField, parent: UnsafeMutableRawPointer, mode: Mode) {
        self.mode = mode
        self.parent = parent
        self.field = field
        textView.field = field
        let context = Unmanaged.passUnretained(self).toOpaque()
        handle = craTextEditOpen(parent, mode.multiline ? 1 : 0, mode.scrollable ? 1 : 0, { context, kind, key, flags, text in
            guard let context else { return 0 }
            let editor = Unmanaged<NativeTextFieldEditor>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { editor.receive(kind, key: key, flags: flags, text: text) ? 1 : 0 }
        }, context)
        guard handle != nil else { return nil }
        updateOptions()
        setText(field.stringValue)
    }

    deinit { craTextEditClose(handle) }

    func updateSelectionColors() {
        guard let field else { return }
        field.effectiveAppearance.performAsCurrentDrawingAppearance {
            let attributes = textView.selectedTextAttributes
            let fill = attributes[.backgroundColor] as? NSColor ?? .selectedTextBackgroundColor
            let ink = attributes[.foregroundColor] as? NSColor ?? .selectedTextColor
            let custom = fill != .selectedTextBackgroundColor || ink != .selectedTextColor
            let caret = textView.insertionPointColor
            let systemCaret = caret == .textColor && field.effectiveAppearance.name != .darkAqua
            craTextEditSetSelectionColors(handle, custom ? 1 : 0, fill.nativeRGB, UInt8((fill.alpha * 255).rounded()),
                                          ink.nativeRGB, UInt8((ink.alpha * 255).rounded()),
                                          systemCaret ? -1 : Int32(caret.nativeRGB))
        }
    }

    func updateOptions() {
        guard let field else { return }
        optionScale = field.window?.backingScaleFactor ?? 1
        let font = field.font ?? .systemFont(ofSize: 13)
        let cue = field.placeholderAttributedString
        let attributes = cue.map { $0.length > 0 ? $0.attributes(at: 0, effectiveRange: nil) : [:] } ?? [:]
        let cueFont = attributes[.font] as? NSFont ?? font
        let appearance = field.effectiveAppearance
        let dark = appearance.name == .darkAqua
        let cueColor = attributes[.foregroundColor] as? NSColor ?? (dark ? .secondaryLabelColor : nil)
        let textColor = field.textColor ?? (dark ? .labelColor : nil)
        let backgroundColor = field.backgroundColor ?? (dark ? .windowBackgroundColor : nil)
        func pixels(_ font: NSFont) -> Int32 { Int32((font.pointSize * optionScale).rounded()) }
        appearance.performAsCurrentDrawingAppearance {
            (Array((field.placeholderString ?? "").utf16) + [0]).withUnsafeBufferPointer {
                var options = CraTextEditOptions(placeholder: $0.baseAddress,
                     fontPixels: pixels(font), fontWeight: font.weight.rawValue, monospaced: font.monospaced ? 1 : 0,
                     bordered: field.isBordered ? 1 : 0, readOnly: field.isEditable ? 0 : 1,
                     textRGB: textColor.map { Int32($0.nativeRGB) } ?? -1,
                     drawsBackground: field.drawsBackground ? 1 : 0,
                     backgroundRGB: backgroundColor.map { Int32($0.nativeRGB) } ?? -1,
                     focusRing: field.focusRingType == .exterior || (field.focusRingType == .default && field.isBordered) ? 1 : 0,
                     cuePixels: pixels(cueFont), cueWeight: cueFont.weight.rawValue, cueMonospaced: cueFont.monospaced ? 1 : 0,
                     cueRGB: cueColor.map { Int32($0.nativeRGB) } ?? -1)
                craTextEditSetOptions(handle, &options)
            }
        }
        updateSelectionColors()
    }

    func setText(_ value: String) {
        guard !receivingText else { return }
        (Array(value.utf16) + [0]).withUnsafeBufferPointer { craTextEditSetText(handle, $0.baseAddress) }
    }

    func place() {
        guard let field, let window = field.window else { return }
        guard window.isVisible, !field.visibleRect.isEmpty else {
            if isPlaced { craTextEditPlace(handle, 0, 0, 0, 0, CraRect()) }
            isPlaced = false
            placement = nil
            return
        }
        let frame = field.convert(field.bounds, to: nil)
        let clip = field.convert(field.visibleRect, to: nil)
        let scale = window.backingScaleFactor
        let height = window.frame.height
        if optionScale != scale { updateOptions() }
        if let placement, placement.frame == frame && placement.clip == clip &&
            placement.scale == scale && placement.height == height { return }
        placement = (frame, clip, scale, height)
        func pixels(_ rect: NSRect) -> CraRect {
            let left = (rect.minX * scale).rounded()
            let top = ((height - rect.maxY) * scale).rounded()
            return CraRect(x: left, y: top, width: (rect.maxX * scale).rounded() - left,
                           height: ((height - rect.minY) * scale).rounded() - top)
        }
        let box = pixels(frame)
        let clipped = pixels(clip)
        isPlaced = box.width > 0 && box.height > 0 && clipped.width > 0 && clipped.height > 0
        craTextEditPlace(handle, Int32(clamping: Int(box.x)), Int32(clamping: Int(box.y)),
                         Int32(clamping: Int(box.width)), Int32(clamping: Int(box.height)), clipped)
    }

    func focus() -> Bool { craTextEditFocus(handle) != 0 }
    var hasFocus: Bool { craTextEditHasFocus(handle) != 0 }
    func resign() { craTextEditResign(handle) }
    func selectAllAtStart() { craTextEditSelectAllAtStart(handle) }

    var selection: NSRange {
        get {
            var start: UInt32 = 0
            var end: UInt32 = 0
            craTextEditSelection(handle, &start, &end)
            return NSRange(location: Int(start), length: Int(end - min(start, end)))
        }
        set {
            let length = field?.stringValue.utf16.count ?? 0
            let start = max(0, min(newValue.location, length))
            let end = start + max(0, min(newValue.length, length - start))
            craTextEditSetSelection(handle, UInt32(clamping: start), UInt32(clamping: end))
        }
    }

    @MainActor private func receive(_ kind: CraTextEditEvent, key: UInt32, flags: UInt32,
                                    text: UnsafePointer<UInt16>?) -> Bool {
        guard let field else { return false }
        switch kind {
        case CraTextChanged:
            guard let text else { return false }
            let value = String(decodingCString: text, as: UTF16.self)
            guard field.stringValue != value else { return false }
            field.applyNativeText(value)
            let notification = Notification(name: NSControl.textDidChangeNotification, object: field)
            func report() {
                field.delegate?.controlTextDidChange(notification)
                NotificationCenter.default.post(notification)
            }
            if key != 0, let scalar = UnicodeScalar(key) {
                let typed = String(scalar)
                let event = NSEvent(type: .keyDown, window: field.window, at: .zero, clickCount: 0,
                                    modifiers: .init(rawValue: UInt(flags)), keyCode: key == 32 ? 49 : 0,
                                    characters: typed, charactersIgnoringModifiers: typed)
                NSApplication.shared.withCurrentEvent(event, perform: report)
            } else {
                report()
            }
            return false
        case CraTextFocused:
            if let window = field.window, window.firstResponder !== textView { window.makeFirstResponder(field) }
            let notification = Notification(name: NSControl.textDidBeginEditingNotification, object: field)
            field.delegate?.controlTextDidBeginEditing(notification)
            NotificationCenter.default.post(notification)
            return false
        case CraTextBlurred:
            let notification = Notification(name: NSControl.textDidEndEditingNotification, object: field)
            field.delegate?.controlTextDidEndEditing(notification)
            NotificationCenter.default.post(notification)
            return false
        case CraTextKey:
            let keyCode: UInt16
            let characters: String?
            switch Int32(key) {
            case VK_RETURN: keyCode = 36; characters = "\r"
            case VK_ESCAPE: keyCode = 53; characters = "\u{1b}"
            case VK_TAB: keyCode = 48; characters = "\t"
            case VK_BACK: keyCode = 51; characters = "\u{8}"
            case VK_UP: keyCode = 126; characters = nil
            case VK_DOWN: keyCode = 125; characters = nil
            case VK_RIGHT: keyCode = 124; characters = nil
            case VK_END: keyCode = 119; characters = nil
            case 0x41: keyCode = 0; characters = "a"
            case 0x4a: keyCode = 38; characters = "j"
            case 0x4b: keyCode = 40; characters = "k"
            case 0x59: keyCode = 16; characters = "y"
            case 0x5a: keyCode = 6; characters = "z"
            default: return false
            }
            var modifiers = NSEvent.ModifierFlags(rawValue: UInt(flags))
            // Windows has one Ctrl key for both sets of shortcuts. J and K
            // in the command editor are AppKit's Control navigation keys.
            if (keyCode == 38 || keyCode == 40), modifiers.contains(.command) {
                modifiers.remove(.command)
                modifiers.insert(.control)
            }
            let event = NSEvent(type: .keyDown, window: field.window, at: .zero, clickCount: 0,
                                modifiers: modifiers, keyCode: keyCode,
                                characters: characters, charactersIgnoringModifiers: characters)
            return dispatch(event: event, checkWindowEquivalent: true)
        default:
            return false
        }
    }

    @MainActor func dispatch(event: NSEvent, checkWindowEquivalent: Bool = false) -> Bool {
        guard let field else { return false }
        if checkWindowEquivalent, let window = field.window,
           NSApplication.shared.withCurrentEvent(event, perform: { window.performKeyEquivalent(with: event) }) {
            return true
        }
        let shortcut = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if shortcut == .command, event.keyCode == 0, event.charactersIgnoringModifiers?.lowercased() == "a" {
            return textView.performAction(named: "selectAll:", sender: nil)
        }
        if !textView.allowsUndo && (shortcut == .command || shortcut == [.command, .shift]) {
            if event.keyCode == 16 || (event.keyCode == 6 && shortcut.contains(.shift)) {
                field.window?.undoManager?.redo()
                return true
            }
            if event.keyCode == 6 {
                field.window?.undoManager?.undo()
                return true
            }
        }

        let name: String
        switch event.keyCode {
        case 36, 76:
            if event.modifierFlags.contains(.command) { name = "noop:" }
            else if event.modifierFlags.contains(.option) { name = "insertNewlineIgnoringFieldEditor:" }
            else { name = "insertNewline:" }
        case 53: name = "cancelOperation:"
        case 48:
            guard shortcut.isSubset(of: .shift) else { return false }
            name = shortcut.contains(.shift) ? "insertBacktab:" : "insertTab:"
        case 51: name = "deleteBackward:"
        case 126: name = "moveUp:"
        case 125: name = "moveDown:"
        case 124: name = "moveRight:"
        case 119: name = "moveToEndOfLine:"
        case 38, 40: name = "noop:"
        default: return false
        }
        return NSApplication.shared.withCurrentEvent(event) {
            if field.delegate?.control(field, textView: textView, doCommandBy: Selector(name)) == true { return true }
            if event.keyCode == 48 { return field.window?.moveKeyView(backward: shortcut.contains(.shift)) ?? false }
            return false
        }
    }
}

public extension NSControl {
    static let textDidBeginEditingNotification = Notification.Name("NSControlTextDidBeginEditingNotification")
    static let textDidEndEditingNotification = Notification.Name("NSControlTextDidEndEditingNotification")
    static let textDidChangeNotification = Notification.Name("NSControlTextDidChangeNotification")
}
