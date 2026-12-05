import Foundation
import WinHost
import WinSDK

@MainActor
public protocol NSTextFieldDelegate: AnyObject {
    func controlTextDidChange(_ notification: Notification)
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
}

public extension NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {}
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool { false }
}

open class NSTextView: NSView {
    weak var field: NSTextField?
    public var delegate: AnyObject? { field }

    public var string: String {
        get { field?.stringValue ?? "" }
        set { field?.stringValue = newValue }
    }

    public var selectedRange: NSRange {
        get { field?.nativeEditor?.selection ?? NSRange(location: 0, length: 0) }
        set { field?.nativeEditor?.selection = newValue }
    }

    public func setSelectedRange(_ range: NSRange) { selectedRange = range }

    @MainActor open override var nextResponder: NSResponder? { field }
}

final class NativeTextFieldEditor {
    private weak var field: NSTextField?
    private(set) var handle: OpaquePointer?
    let parent: UnsafeMutableRawPointer
    let textView = NSTextView()
    var receivingText = false
    private(set) var isPlaced = false
    private var placement: (frame: NSRect, clip: NSRect, scale: CGFloat, height: CGFloat)?
    private var optionScale: CGFloat = 0

    init?(field: NSTextField, parent: UnsafeMutableRawPointer) {
        self.parent = parent
        self.field = field
        textView.field = field
        let context = Unmanaged.passUnretained(self).toOpaque()
        handle = craTextEditOpen(parent, { context, kind, key, flags, text in
            guard let context else { return 0 }
            let editor = Unmanaged<NativeTextFieldEditor>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { editor.receive(kind, key: key, flags: flags, text: text) ? 1 : 0 }
        }, context)
        guard handle != nil else { return nil }
        updateOptions()
        setText(field.stringValue)
    }

    deinit { craTextEditClose(handle) }

    func updateOptions() {
        guard let field else { return }
        optionScale = field.window?.backingScaleFactor ?? 1
        let font = Int32(((field.font?.pointSize ?? 13) * optionScale).rounded())
        let string = (field.placeholderString ?? "").utf16
        (Array(string) + [0]).withUnsafeBufferPointer {
            craTextEditSetOptions(handle, $0.baseAddress, font, field.isBordered ? 1 : 0, field.isEditable ? 0 : 1)
        }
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
            case 0x4a: keyCode = 38; characters = "j"
            case 0x4b: keyCode = 40; characters = "k"
            default: return false
            }
            let event = NSEvent(type: .keyDown, window: field.window, at: .zero, clickCount: 0,
                                modifiers: .init(rawValue: UInt(flags)), keyCode: keyCode,
                                characters: characters, charactersIgnoringModifiers: characters)
            return dispatch(event: event)
        default:
            return false
        }
    }

    @MainActor func dispatch(event: NSEvent) -> Bool {
        guard let field else { return false }
        let name: String
        switch event.keyCode {
        case 36, 76:
            if event.modifierFlags.contains(.command) { name = "noop:" }
            else if event.modifierFlags.contains(.option) { name = "insertNewlineIgnoringFieldEditor:" }
            else { name = "insertNewline:" }
        case 53: name = "cancelOperation:"
        case 48: name = "insertTab:"
        case 51: name = "deleteBackward:"
        case 126: name = "moveUp:"
        case 125: name = "moveDown:"
        case 124: name = "moveRight:"
        case 119: name = "moveToEndOfLine:"
        case 38, 40: name = "noop:"
        default: return false
        }
        return NSApplication.shared.withCurrentEvent(event) {
            field.delegate?.control(field, textView: textView, doCommandBy: Selector(name)) ?? false
        }
    }
}

public extension NSControl {
    static let textDidChangeNotification = Notification.Name("NSControlTextDidChangeNotification")
}
