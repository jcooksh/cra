import Foundation
import CraControls

/// A Swift action emitted by the compatibility translator. The receiver is
/// checked against the original declaring type before the method is called.
public struct Selector {
    private let action: (AnyObject, AnyObject?) -> Bool
    let accepts: (AnyObject, AnyObject?) -> Bool

    public init<Target: AnyObject>(_ target: Target.Type, invoke: @escaping (Target) -> Void) {
        accepts = { object, _ in object is Target }
        action = { object, _ in
            guard let receiver = object as? Target else { return false }
            invoke(receiver)
            return true
        }
    }

    public init<Target: AnyObject, Sender: AnyObject>(_ target: Target.Type, sender: Sender.Type,
                                                    invoke: @escaping (Target, Sender) -> Void) {
        accepts = { object, sender in object is Target && sender is Sender }
        action = { object, sender in
            guard let receiver = object as? Target, let sender = sender as? Sender else { return false }
            invoke(receiver, sender)
            return true
        }
    }

    @discardableResult
    public func perform(on target: AnyObject, sender: AnyObject? = nil) -> Bool { action(target, sender) }
}

public struct NSFont {
    public enum Weight { case regular, semibold }
    public let pointSize: CGFloat
    let isBold: Bool

    public static func systemFont(ofSize pointSize: CGFloat, weight: Weight = .regular) -> NSFont {
        NSFont(pointSize: pointSize.isFinite ? min(2048, max(1, pointSize)) : 13, isBold: weight == .semibold)
    }
}

public enum NSLineBreakMode {
    case byClipping, byTruncatingTail
}

public extension NSColor {
    static var windowBackgroundColor: NSColor { system(CraWindowBackground) }
    static var labelColor: NSColor { system(CraLabelInk) }
    static var separatorColor: NSColor { system(CraSeparator) }
    static var secondaryLabelColor: NSColor { system(CraSecondaryInk) }
    static var linkColor: NSColor { system(CraLinkInk) }

    private static func system(_ role: CraControlColor) -> NSColor {
        let rgb = craControlColor(role)
        return NSColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    fileprivate var nativeRGB: UInt32 {
        UInt32((red * 255).rounded()) << 16 | UInt32((green * 255).rounded()) << 8 | UInt32((blue * 255).rounded())
    }
}

private struct ControlAppearance {
    let text: String
    let font: NSFont
    let color: NSColor
    var truncate = false
    var centered = false
    var button = CraNotAButton
    var pressed = false
    var closeIcon = false
    var wraps = false
    var enabled = true
}

private protocol NativeControlDrawing {
    var controlAppearance: ControlAppearance { get }
}

private func measured(_ text: String, using font: NSFont, wrapWidth: CGFloat? = nil) -> NSSize {
    let utf16 = Array(text.utf16) + [0]
    let width = wrapWidth.map { Int32(min(Double(Int32.max), max(1, Double($0.rounded(.down))))) } ?? 0
    let size = utf16.withUnsafeBufferPointer {
        craMeasureLabel($0.baseAddress, Int32(font.pointSize.rounded()), width, font.isBold ? 1 : 0)
    }
    return NSSize(width: CGFloat(size.width), height: CGFloat(size.height))
}

open class NSControl: NSView {
    public enum StateValue: Int { case off, on }
}

open class NSTextField: NSControl {
    public var stringValue = "" { didSet { needsDisplay = true } }
    public var font: NSFont? { didSet { needsDisplay = true } }
    public var textColor: NSColor? { didSet { needsDisplay = true } }
    public var wraps = false { didSet { needsDisplay = true } }
    public var lineBreakMode: NSLineBreakMode = .byClipping { didSet { needsDisplay = true } }

    private var resolvedFont: NSFont { font ?? .systemFont(ofSize: 13) }

    public convenience init(labelWithString value: String) {
        self.init(frame: .zero)
        stringValue = value
    }

    open override var fittingSize: NSSize { fittingSize(proposedWidth: nil) }

    public func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        measured(stringValue, using: resolvedFont, wrapWidth: wraps ? proposedWidth : nil)
    }

    open override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NSTextField: NativeControlDrawing {
    fileprivate var controlAppearance: ControlAppearance {
        ControlAppearance(text: stringValue, font: resolvedFont, color: textColor ?? .labelColor,
                          truncate: lineBreakMode == .byTruncatingTail, wraps: wraps)
    }
}

open class NSButton: NSControl {
    public enum BezelStyle { case push }
    public enum ImagePosition { case noImage, imageOnly }
    public enum ButtonType { case momentaryPushIn, `switch` }

    public private(set) var buttonType: ButtonType = .momentaryPushIn
    public var state: StateValue = .off { didSet { needsDisplay = true } }
    public func setButtonType(_ type: ButtonType) { buttonType = type; needsDisplay = true }

    public var title = "" { didSet { needsDisplay = true } }
    public var bezelStyle: BezelStyle = .push { didSet { needsDisplay = true } }
    public var isBordered = true { didSet { needsDisplay = true } }
    public var image: NSImage? { didSet { needsDisplay = true } }
    public var imagePosition: ImagePosition = .noImage { didSet { needsDisplay = true } }
    public var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    public var isEnabled = true { didSet { needsDisplay = true } }
    public weak var target: AnyObject?
    public var action: Selector?

    private let buttonFont = NSFont.systemFont(ofSize: 13)
    private var tracking = false
    private var pressed = false { didSet { if oldValue != pressed { needsDisplay = true } } }

    open override var fittingSize: NSSize {
        if imagePosition == .imageOnly { return NSSize(width: 24, height: 24) }
        let textSize = measured(title, using: buttonFont)
        if buttonType == .switch {
            return NSSize(width: textSize.width + 20, height: max(15, textSize.height))
        }
        let width = textSize.width + (isBordered ? 20 : 6)
        let height = textSize.height + (isBordered ? 8 : 2)
        return NSSize(width: width, height: height)
    }

    @MainActor open override var acceptsFirstResponder: Bool { isEnabled }

    @MainActor open override func keyDown(with event: NSEvent) {
        guard [36, 49, 76].contains(event.keyCode),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return super.keyDown(with: event)
        }
        if !event.isARepeat { performClick(self) }
    }

    open override func mouseDown(with event: NSEvent) {
        tracking = isEnabled && contains(event)
        pressed = tracking
    }

    open override func mouseDragged(with event: NSEvent) {
        pressed = tracking && isEnabled && contains(event)
    }

    open override func mouseUp(with event: NSEvent) {
        let activates = tracking && isEnabled && contains(event) && !event.phase.contains(.cancelled)
        cancelPointerTracking()
        if activates { performClick(self) }
    }

    override func cancelPointerTracking() {
        tracking = false
        pressed = false
    }

    private func contains(_ event: NSEvent) -> Bool {
        bounds.contains(convert(event.locationInWindow, from: nil))
    }

    open func performClick(_ sender: Any?) {
        guard isEnabled, let target else { return }
        if buttonType == .switch { state = state == .on ? .off : .on }
        action?.perform(on: target, sender: self)
    }
}

extension NSButton: NativeControlDrawing {
    fileprivate var controlAppearance: ControlAppearance {
        let color = isEnabled ? contentTintColor ?? .labelColor : .secondaryLabelColor
        let nativeButton: CraControlButton
        if buttonType == .switch { nativeButton = state == .on ? CraCheckedCheckbox : CraCheckbox }
        else { nativeButton = isBordered ? CraPushButton : CraNotAButton }
        return ControlAppearance(text: title, font: buttonFont, color: color, centered: buttonType != .switch,
                                 button: nativeButton, pressed: pressed,
                                 closeIcon: imagePosition == .imageOnly && image?.systemSymbolName == "xmark",
                                 enabled: isEnabled)
    }
}

public extension NSWindow {
    /// Renders the controls in device pixels, overlaying their view layers.
    func renderNativeControls(in dc: UnsafeMutableRawPointer, windowHeight: CGFloat, scale: CGFloat) {
        func pixels(_ rect: NSRect) -> CraControlRect {
            CraControlRect(x: Int32((rect.minX * scale).rounded()), y: Int32(((windowHeight - rect.maxY) * scale).rounded()),
                           width: Int32((rect.width * scale).rounded()), height: Int32((rect.height * scale).rounded()))
        }

        renderControls { view, frame, clip, opacity in
            guard opacity > 0, let control = view as? any NativeControlDrawing else { return }
            let appearance = control.controlAppearance
            let text = Array(appearance.text.utf16) + [0]
            text.withUnsafeBufferPointer {
                craPaintControl(dc, pixels(frame), pixels(clip), $0.baseAddress, Int32((appearance.font.pointSize * scale).rounded()),
                                appearance.color.nativeRGB, appearance.truncate ? 1 : 0, appearance.centered ? 1 : 0,
                                appearance.button, appearance.pressed ? 1 : 0, appearance.closeIcon ? 1 : 0,
                                appearance.wraps ? 1 : 0, appearance.font.isBold ? 1 : 0, appearance.enabled ? 1 : 0)
            }
        }
    }
}
