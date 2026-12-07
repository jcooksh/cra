#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
#endif
import Foundation
import CraControls
import WinHost

/// A Swift action emitted by the compatibility translator. The receiver is
/// checked against the original declaring type before the method is called.
public struct Selector: Equatable {
    private let action: (AnyObject, AnyObject?) -> Bool
    let accepts: (AnyObject, AnyObject?) -> Bool
    let name: String?
    private let identity = UUID()

    public init(_ name: String) {
        self.name = name
        action = { _, _ in false }
        accepts = { _, _ in false }
    }

    @MainActor func canDispatch(to target: AnyObject, sender: AnyObject?) -> Bool {
        if let name, let responder = target as? NSResponder, responder.acceptsAction(named: name) { return true }
        return accepts(target, sender)
    }

    @MainActor func dispatch(to target: AnyObject, sender: AnyObject?) -> Bool {
        if let name, let responder = target as? NSResponder, responder.acceptsAction(named: name) {
            return responder.performAction(named: name, sender: sender)
        }
        return perform(on: target, sender: sender)
    }

    public static func == (lhs: Selector, rhs: Selector) -> Bool {
        if let name = lhs.name { return name == rhs.name }
        return lhs.identity == rhs.identity
    }

    public init<Target: AnyObject>(_ target: Target.Type, invoke: @escaping (Target) -> Void) {
        name = nil
        accepts = { object, _ in object is Target }
        action = { object, _ in
            guard let receiver = object as? Target else { return false }
            invoke(receiver)
            return true
        }
    }

    public init<Target: AnyObject, Sender: AnyObject>(_ target: Target.Type, sender: Sender.Type, name: String? = nil,
                                                    invoke: @escaping (Target, Sender) -> Void) {
        self.name = name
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

public struct NSFontTraitMask: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let italicFontMask = Self(rawValue: 1 << 0)
    public static let boldFontMask = Self(rawValue: 1 << 1)
    public static let unboldFontMask = Self(rawValue: 1 << 2)
    public static let nonStandardCharacterSetFontMask = Self(rawValue: 1 << 3)
    public static let narrowFontMask = Self(rawValue: 1 << 4)
    public static let expandedFontMask = Self(rawValue: 1 << 5)
    public static let condensedFontMask = Self(rawValue: 1 << 6)
    public static let smallCapsFontMask = Self(rawValue: 1 << 7)
    public static let posterFontMask = Self(rawValue: 1 << 8)
    public static let compressedFontMask = Self(rawValue: 1 << 9)
    public static let fixedPitchFontMask = Self(rawValue: 1 << 10)
    public static let unitalicFontMask = Self(rawValue: 1 << 24)
}

public final class NSFontDescriptor: NSObject {
    public struct AttributeName: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.init(rawValue: rawValue) }

        public static let family = Self("NSFontFamilyAttribute")
        public static let name = Self("NSFontNameAttribute")
        public static let face = Self("NSFontFaceAttribute")
        public static let size = Self("NSFontSizeAttribute")
        public static let visibleName = Self("NSFontVisibleNameAttribute")
        public static let matrix = Self("NSFontMatrixAttribute")
        public static let variation = Self("NSCTFontVariationAttribute")
        public static let characterSet = Self("NSFontCharacterSetAttribute")
        public static let cascadeList = Self("NSFontCascadeListAttribute")
        public static let traits = Self("NSFontTraitsAttribute")
        public static let fixedAdvance = Self("NSFontFixedAdvanceAttribute")
        public static let featureSettings = Self("NSFontFeatureSettingsAttribute")
    }

    public enum SystemDesign: String, Sendable {
        case `default`, serif, rounded, monospaced
    }

    public struct SymbolicTraits: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let italic = Self(rawValue: 1 << 0)
        public static let bold = Self(rawValue: 1 << 1)
        public static let expanded = Self(rawValue: 1 << 5)
        public static let condensed = Self(rawValue: 1 << 6)
        public static let monoSpace = Self(rawValue: 1 << 10)
    }

    public let pointSize: CGFloat
    let weight: NSFont.Weight
    let design: SystemDesign
    let familyName: String?
    public let symbolicTraits: SymbolicTraits
    public let fontAttributes: [AttributeName: Any]

    init(pointSize: CGFloat, weight: NSFont.Weight, design: SystemDesign = .default,
         familyName: String? = nil, symbolicTraits: SymbolicTraits = [],
         fontAttributes: [AttributeName: Any] = [:]) {
        self.pointSize = pointSize
        self.weight = weight
        self.design = design
        self.familyName = familyName
        self.symbolicTraits = symbolicTraits
        self.fontAttributes = fontAttributes
        super.init()
    }

    public convenience init(fontAttributes attributes: [AttributeName: Any] = [:]) {
        let size = (attributes[.size] as? CGFloat)
            ?? (attributes[.size] as? Double).map { CGFloat($0) }
            ?? (attributes[.size] as? NSNumber).map { CGFloat($0.doubleValue) }
            ?? 0
        let family = (attributes[.family] as? String) ?? (attributes[.name] as? String)
        self.init(pointSize: size, weight: .regular, design: .default,
                  familyName: family, symbolicTraits: [], fontAttributes: attributes)
    }

    public func addingAttributes(_ attributes: [AttributeName: Any] = [:]) -> NSFontDescriptor {
        var merged = fontAttributes
        for (key, value) in attributes { merged[key] = value }
        let nextSize = (attributes[.size] as? CGFloat)
            ?? (attributes[.size] as? Double).map { CGFloat($0) }
            ?? (attributes[.size] as? NSNumber).map { CGFloat($0.doubleValue) }
            ?? pointSize
        let nextFamily = (attributes[.family] as? String) ?? (attributes[.name] as? String) ?? familyName
        return NSFontDescriptor(pointSize: nextSize, weight: weight, design: design,
                                familyName: nextFamily, symbolicTraits: symbolicTraits,
                                fontAttributes: merged)
    }

    public func withDesign(_ design: SystemDesign) -> NSFontDescriptor? {
        NSFontDescriptor(pointSize: pointSize, weight: weight, design: design,
                         familyName: familyName, symbolicTraits: symbolicTraits,
                         fontAttributes: fontAttributes)
    }

    public func withSymbolicTraits(_ symbolicTraits: SymbolicTraits) -> NSFontDescriptor {
        let nextWeight: NSFont.Weight = symbolicTraits.contains(.bold) ? .bold : weight
        let nextDesign: SystemDesign = symbolicTraits.contains(.monoSpace) ? .monospaced : design
        return NSFontDescriptor(pointSize: pointSize, weight: nextWeight, design: nextDesign,
                                familyName: familyName, symbolicTraits: symbolicTraits,
                                fontAttributes: fontAttributes)
    }
}

public final class NSFontManager: NSObject {
    public static let shared = NSFontManager()

    public func font(withFamily family: String, traits fontTraitMask: NSFontTraitMask,
                     weight: Int, size: CGFloat) -> NSFont? {
        let resolvedWeight: NSFont.Weight
        if fontTraitMask.contains(.boldFontMask) || weight >= 9 { resolvedWeight = .bold }
        else if weight >= 7 { resolvedWeight = .semibold }
        else if weight >= 6 { resolvedWeight = .medium }
        else if weight <= 3 { resolvedWeight = .light }
        else { resolvedWeight = .regular }
        let lower = family.lowercased()
        if lower.contains("mono") || lower.contains("courier") || lower.contains("consolas") || fontTraitMask.contains(.fixedPitchFontMask) {
            return .monospacedSystemFont(ofSize: size, weight: resolvedWeight)
        }
        if lower.contains("serif") || lower.contains("georgia") || lower.contains("times") {
            return .serifSystemFont(ofSize: size, weight: resolvedWeight)
        }
        return .systemFont(ofSize: size, weight: resolvedWeight)
    }
}

public struct NSFont: Equatable {
    public enum Weight: Int32 { case light = 300, regular = 400, medium = 500, semibold = 600, bold = 700, heavy = 800, black = 900 }
    public struct Width: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public init(_ rawValue: CGFloat) { self.rawValue = rawValue }
        public static let compressed = Self(-0.5)
        public static let condensed = Self(-0.25)
        public static let standard = Self(0)
        public static let expanded = Self(0.25)
    }
    public static func systemFontSize(for size: NSControl.ControlSize) -> CGFloat {
        switch size {
        case .mini: return 9
        case .small: return 11
        case .regular: return 13
        case .large: return 15
        }
    }
    public let pointSize: CGFloat
    let weight: Weight
    let nativeFamily: Int32
    var monospaced: Bool { nativeFamily == 1 }
    @_spi(WindowsHosting) public var usesSerif: Bool { nativeFamily == 2 }

    private var metrics: CraFontMetrics { craControlFontMetrics(weight.rawValue, nativeFamily) }

    public var ascender: CGFloat { pointSize * CGFloat(metrics.ascent) }
    public var descender: CGFloat { pointSize * CGFloat(metrics.descent) }
    public var leading: CGFloat { pointSize * CGFloat(metrics.lineGap) }
    public var capHeight: CGFloat { pointSize * CGFloat(metrics.capHeight) }
    public var xHeight: CGFloat { pointSize * CGFloat(metrics.xHeight) }

    public var fontDescriptor: NSFontDescriptor {
        let design: NSFontDescriptor.SystemDesign = nativeFamily == 1 ? .monospaced : (nativeFamily == 2 ? .serif : .default)
        return NSFontDescriptor(pointSize: pointSize, weight: weight, design: design)
    }

    private init(pointSize: CGFloat, weight: Weight, family: Int32) {
        self.pointSize = pointSize.isFinite ? min(2048, max(1, pointSize)) : 13
        self.weight = weight
        nativeFamily = family
    }

    public init?(name fontName: String, size fontSize: CGFloat) {
        let lower = fontName.lowercased()
        let family: Int32 = (lower.contains("mono") || lower.contains("courier") || lower.contains("consolas")) ? 1 :
            ((lower.contains("serif") || lower.contains("georgia") || lower.contains("times")) ? 2 : 0)
        let weight: Weight = lower.contains("bold") ? .bold : (lower.contains("medium") ? .medium : .regular)
        self.init(pointSize: fontSize > 0 ? fontSize : 13, weight: weight, family: family)
    }

    public init?(descriptor fontDescriptor: NSFontDescriptor, size: CGFloat) {
        let family: Int32
        switch fontDescriptor.design {
        case .monospaced: family = 1
        case .serif: family = 2
        case .default, .rounded: family = 0
        }
        let resolvedSize = size > 0 ? size : fontDescriptor.pointSize
        self.init(pointSize: resolvedSize, weight: fontDescriptor.weight, family: family)
    }

    @_spi(WindowsHosting)
    public func replacingWeight(_ weight: Weight) -> Self {
        NSFont(pointSize: pointSize, weight: weight, family: nativeFamily)
    }

    public static func systemFont(ofSize pointSize: CGFloat, weight: Weight = .regular) -> NSFont {
        NSFont(pointSize: pointSize, weight: weight, family: 0)
    }

    public static func systemFont(ofSize pointSize: CGFloat, weight: Weight, width: Width) -> NSFont {
        NSFont(pointSize: pointSize, weight: weight, family: 0)
    }

    public static func boldSystemFont(ofSize pointSize: CGFloat) -> NSFont {
        NSFont(pointSize: pointSize, weight: .bold, family: 0)
    }

    public static func monospacedSystemFont(ofSize pointSize: CGFloat, weight: Weight = .regular) -> NSFont {
        NSFont(pointSize: pointSize, weight: weight, family: 1)
    }

    public static func monospacedDigitSystemFont(ofSize pointSize: CGFloat, weight: Weight = .regular) -> NSFont {
        NSFont(pointSize: pointSize, weight: weight, family: 0)
    }

    @_spi(WindowsHosting) public static func serifSystemFont(ofSize pointSize: CGFloat, weight: Weight = .regular) -> NSFont {
        NSFont(pointSize: pointSize, weight: weight, family: 2)
    }
}

public enum NSTextAlignment: Int32 { case left, center, right, justified, natural }

public enum NSLineBreakMode {
    case byClipping, byTruncatingHead, byTruncatingMiddle, byTruncatingTail, byWordWrapping, byCharWrapping
}

public extension NSColor {
    static let windowBackgroundColor = adaptiveSystem(.windowBackground, dark: 0x202020)
    static let labelColor = adaptiveSystem(.label, dark: 0xF5F5F5)
    static let textColor = labelColor
    static let selectedTextBackgroundColor = NSColor(name: "selectedTextBackgroundColor") { _ in system(CraSelectionFill) }
    static let unemphasizedSelectedTextBackgroundColor = NSColor(name: "unemphasizedSelectedTextBackgroundColor") { _ in system(CraInactiveSelectionFill) }
    static let selectedTextColor = NSColor(name: "selectedTextColor") { _ in system(CraSelectionInk) }
    static let separatorColor = adaptiveSystem(.separator, dark: 0x555555)
    static let secondaryLabelColor = adaptiveSystem(.secondary, dark: 0xB9B9B9)
    static let tertiaryLabelColor = labelColor.multiplyingAlpha(by: 0.40)
    static let linkColor = adaptiveSystem(.link, dark: 0x69B6FF)
    static let controlAccentColor = NSColor(name: "controlAccentColor") { _ in system(CraSelectionFill) }

    static let systemRed = adaptiveTint(light: 0xFF3B30, dark: 0xFF453A)
    static let systemGreen = adaptiveTint(light: 0x28A745, dark: 0x30D158)
    static let systemOrange = adaptiveTint(light: 0xFF9500, dark: 0xFF9F0A)
    static let systemYellow = adaptiveTint(light: 0xFFCC00, dark: 0xFFD60A)
    static let systemPurple = adaptiveTint(light: 0xAF52DE, dark: 0xBF5AF2)
    static let systemTeal = adaptiveTint(light: 0x30B0C7, dark: 0x40CBE0)

    // Keep the user's native system colors in light and contrast themes.
    private enum SystemColorRole: Sendable {
        case windowBackground, label, separator, secondary, link

        var native: CraControlColor {
            switch self {
            case .windowBackground: CraWindowBackground
            case .label: CraLabelInk
            case .separator: CraSeparator
            case .secondary: CraSecondaryInk
            case .link: CraLinkInk
            }
        }
    }

    private static func adaptiveSystem(_ role: SystemColorRole, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            if appearance.name == .darkAqua, craSystemHighContrast() == 0 {
                return rgb(dark)
            }
            return system(role.native)
        }
    }

    private static func adaptiveTint(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { rgb($0.name == .darkAqua ? dark : light) }
    }

    fileprivate static func system(_ role: CraControlColor) -> NSColor {
        rgb(craControlColor(role))
    }

    private static func rgb(_ rgb: UInt32) -> NSColor {
        return NSColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    var nativeRGB: UInt32 {
        UInt32((red * 255).rounded()) << 16 | UInt32((green * 255).rounded()) << 8 | UInt32((blue * 255).rounded())
    }
}

private struct ControlAppearance {
    let text: String
    let font: NSFont
    let color: NSColor
    var truncate = false
    var alignment = NSTextAlignment.left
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
        craMeasureLabel($0.baseAddress, Int32(font.pointSize.rounded()), width, font.weight.rawValue)
    }
    return NSSize(width: CGFloat(size.width), height: CGFloat(size.height))
}

open class NSControl: NSView {
    fileprivate var defaultTag: Int { 0 }
    private var assignedTag: Int?
    open override var tag: Int {
        get { assignedTag ?? defaultTag }
        set { assignedTag = newValue }
    }
    public enum ControlSize { case mini, small, regular, large }
    public var controlSize: ControlSize = .regular { didSet { needsDisplay = true } }
    open override var mouseDownCanMoveWindow: Bool { false }
    public func sizeToFit() { setFrameSize(fittingSize) }
    public enum StateValue: Int { case off, on }
}

public enum NSFocusRingType { case `default`, none, exterior }

open class NSTextFieldCell: NSObject {
    public fileprivate(set) weak var controlView: NSView?
    public var stringValue: String { didSet { field?.cellTextChanged() } }
    public var font: NSFont? { didSet { field?.cellAppearanceChanged() } }
    public var wraps = false { didSet { field?.cellAppearanceChanged() } }
    public var usesSingleLineMode = false { didSet { field?.cellAppearanceChanged() } }
    public var isScrollable = true { didSet { field?.cellAppearanceChanged() } }
    public var truncatesLastVisibleLine = false { didSet { field?.needsDisplay = true } }
    public var lineBreakMode: NSLineBreakMode = .byClipping { didSet { field?.cellAppearanceChanged() } }
    private var field: NSTextField? { controlView as? NSTextField }
    private var accessibilitySelectedRange = NSRange(location: 0, length: 0)

    public init(textCell: String) {
        stringValue = textCell
        super.init()
    }

    var resolvedFont: NSFont { font ?? .systemFont(ofSize: 13) }
    var wrapsText: Bool { !usesSingleLineMode && (wraps || lineBreakMode == .byWordWrapping) }
    public var cellSize: NSSize { field?.fittingSize ?? measured(stringValue, using: resolvedFont) }
    public func cellSize(forBounds bounds: NSRect) -> NSSize {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let size = field?.fittingSize(proposedWidth: bounds.width)
            ?? measured(stringValue, using: resolvedFont, wrapWidth: wrapsText ? bounds.width : nil)
        return NSSize(width: min(bounds.width, size.width), height: min(bounds.height, size.height))
    }

    @preconcurrency @MainActor open func accessibilityNumberOfCharacters() -> Int {
        if let editor = field?.currentEditor() { return editor.string.utf16.count }
        return stringValue.utf16.count
    }

    @preconcurrency @MainActor open func accessibilitySelectedTextRange() -> NSRange {
        if let editor = field?.currentEditor() { return editor.selectedRange }
        return accessibilitySelectedRange
    }

    @preconcurrency @MainActor open func setAccessibilitySelectedTextRange(_ selectedTextRange: NSRange) {
        accessibilitySelectedRange = selectedTextRange
        field?.currentEditor()?.setSelectedRange(selectedTextRange)
    }

    @preconcurrency @MainActor open func accessibilitySelectedText() -> String? {
        let text = field?.currentEditor()?.string ?? stringValue
        let range = accessibilitySelectedTextRange()
        let utf16 = text.utf16
        let start = max(0, min(range.location, utf16.count))
        let end = max(start, min(start + max(0, range.length), utf16.count))
        let startIndex = utf16.index(utf16.startIndex, offsetBy: start)
        let endIndex = utf16.index(utf16.startIndex, offsetBy: end)
        return String(text[startIndex..<endIndex])
    }

    @preconcurrency @MainActor open func setAccessibilitySelectedText(_ selectedText: String?) {
        let replacement = selectedText ?? ""
        if let editor = field?.currentEditor() {
            let text = editor.string as NSString
            let range = editor.selectedRange
            let start = max(0, min(range.location, text.length))
            let length = max(0, min(range.length, text.length - start))
            editor.string = text.replacingCharacters(in: NSRange(location: start, length: length), with: replacement)
            let nextRange = NSRange(location: start + replacement.utf16.count, length: 0)
            editor.setSelectedRange(nextRange)
            accessibilitySelectedRange = nextRange
            return
        }
        let text = stringValue as NSString
        let start = max(0, min(accessibilitySelectedRange.location, text.length))
        let length = max(0, min(accessibilitySelectedRange.length, text.length - start))
        stringValue = text.replacingCharacters(in: NSRange(location: start, length: length), with: replacement)
        accessibilitySelectedRange = NSRange(location: start + replacement.utf16.count, length: 0)
    }
}

open class NSTextField: NSControl {
    private(set) var attributedLabel: NSAttributedString?
    private var settingLabel = false

    public var cell: NSTextFieldCell? = NSTextFieldCell(textCell: "") {
        didSet {
            if oldValue !== cell {
                oldValue?.controlView = nil
                if let cell, let previousOwner = cell.controlView as? NSTextField, previousOwner !== self {
                    previousOwner.cell = nil
                }
                cell?.controlView = self
                cellTextChanged()
                cellAppearanceChanged()
            }
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        cell?.controlView = self
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        cell?.controlView = self
    }

    public var stringValue: String {
        get { cell?.stringValue ?? "" }
        set { setLabel(newValue, attributes: nil) }
    }

    public var attributedStringValue: NSAttributedString {
        get {
            attributedLabel ?? NSAttributedString(string: stringValue, attributes: [
                .font: resolvedFont, .foregroundColor: textColor ?? .labelColor
            ])
        }
        set { setLabel(newValue.string, attributes: NSAttributedString(attributedString: newValue)) }
    }

    private func setLabel(_ value: String, attributes: NSAttributedString?) {
        guard let cell, value != cell.stringValue || attributedLabel != nil || attributes != nil else { return }
        attributedLabel = attributes
        settingLabel = true
        cell.stringValue = value
        settingLabel = false
    }

    fileprivate func cellTextChanged() {
        if !settingLabel { attributedLabel = nil }
        needsDisplay = true
        nativeEditor?.setText(stringValue)
    }

    fileprivate func cellAppearanceChanged() {
        needsDisplay = true
        refreshNativeEditor()
        nativeEditor?.updateOptions()
    }

    public var font: NSFont? {
        get { cell?.font }
        set { cell?.font = newValue }
    }
    public var isEditable = true { didSet { refreshNativeEditor(); nativeEditor?.updateOptions() } }
    public var isSelectable = true { didSet { if oldValue != isSelectable { refreshNativeEditor() } } }
    @_spi(WindowsHosting) public var usesSelectionEditorOnFocus = false {
        didSet { if oldValue != usesSelectionEditorOnFocus { refreshNativeEditor() } }
    }
    public var isBordered = true { didSet { nativeEditor?.updateOptions() } }
    public var drawsBackground = true { didSet { needsDisplay = true; nativeEditor?.updateOptions() } }
    public var backgroundColor: NSColor? { didSet { needsDisplay = true; nativeEditor?.updateOptions() } }
    public var focusRingType: NSFocusRingType = .default { didSet { nativeEditor?.updateOptions() } }
    public var isBezeled: Bool {
        get { isBordered }
        set { isBordered = newValue }
    }
    public var placeholderString: String? { didSet { nativeEditor?.updateOptions() } }
    public var placeholderAttributedString: NSAttributedString? {
        didSet { placeholderString = placeholderAttributedString?.string }
    }
    public weak var delegate: (any NSTextFieldDelegate)?
    var nativeEditor: NativeTextFieldEditor?
    private var presentationObserver: UUID?
    private weak var presentationWindow: NSWindow?
    private var requestsNativeFocus = false

    public convenience init(string value: String) {
        self.init(frame: .zero)
        stringValue = value
    }

    open override var intrinsicContentSize: NSSize { fittingSize }
    open override var firstBaselineOffsetFromTop: CGFloat { resolvedFont.ascender }

    open func selectText(_ sender: Any?) {
        guard isEditable || isSelectable else { return }
        _ = window?.makeFirstResponder(self)
        nativeEditor?.textView.selectAll(sender)
    }

    @MainActor open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = presentationObserver { presentationWindow?.removePlatformPresentationObserver(observer) }
        presentationWindow = window
        presentationObserver = window?.addPlatformPresentationObserver { [weak self] in self?.refreshNativeEditor() }
        nativeEditor = nil
        if window == nil { requestsNativeFocus = false }
        refreshNativeEditor()
    }

    func refreshNativeEditor() {
        guard cell != nil, isEditable || isSelectable, let window, let handle = window.nativeWindowHandle else {
            nativeEditor = nil
            return
        }
        if usesSelectionEditorOnFocus && !isEditable && !requestsNativeFocus && nativeEditor?.hasFocus != true {
            nativeEditor = nil
            return
        }
        let mode = NativeTextFieldEditor.Mode(multiline: cell?.wrapsText == true, scrollable: cell?.isScrollable == true)
        if nativeEditor?.parent != handle || nativeEditor?.mode != mode {
            let selection = nativeEditor?.selection
            if nativeEditor?.hasFocus == true { requestsNativeFocus = true }
            nativeEditor = nil
            nativeEditor = NativeTextFieldEditor(field: self, parent: handle, mode: mode)
            if let selection { nativeEditor?.selection = selection }
        }
        nativeEditor?.place()
        if requestsNativeFocus && nativeEditor?.focus() == true { requestsNativeFocus = false }
    }

    @MainActor open override var acceptsFirstResponder: Bool { isEditable || isSelectable }

    @MainActor open override func becomeFirstResponder() -> Bool { acceptsFirstResponder }

    @MainActor open override func resignFirstResponder() -> Bool {
        requestsNativeFocus = false
        nativeEditor?.resign()
        if usesSelectionEditorOnFocus && !isEditable {
            DispatchQueue.main.async { [weak self] in self?.refreshNativeEditor() }
        }
        return true
    }

    @MainActor func focusPlatformEditor() -> Bool {
        guard acceptsFirstResponder else { return false }
        requestsNativeFocus = true
        refreshNativeEditor()
        return true
    }

    public func currentEditor() -> NSTextView? {
        guard let nativeEditor, nativeEditor.hasFocus else { return nil }
        return nativeEditor.textView
    }

    @MainActor open override func keyDown(with event: NSEvent) {
        if let nativeEditor, nativeEditor.dispatch(event: event) { return }
        super.keyDown(with: event)
    }

    func applyNativeText(_ value: String) {
        nativeEditor?.receivingText = true
        defer { nativeEditor?.receivingText = false }
        stringValue = value
    }
    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        nativeEditor?.updateOptions()
    }
    public var textColor: NSColor? {
        didSet {
            needsDisplay = true
            nativeEditor?.updateOptions()
        }
    }
    public var alignment: NSTextAlignment = .left { didSet { needsDisplay = true } }
    public var wraps: Bool {
        get { cell?.wraps ?? false }
        set { cell?.wraps = newValue }
    }
    public var usesSingleLineMode: Bool {
        get { cell?.usesSingleLineMode ?? false }
        set { cell?.usesSingleLineMode = newValue }
    }
    public var maximumNumberOfLines = 0 { didSet { needsDisplay = true } }
    public var preferredMaxLayoutWidth: CGFloat = 0 { didSet { needsDisplay = true } }

    @_spi(WindowsHosting)
    public var hostedParagraph: (lineLimit: Int, lineSpacing: CGFloat)? {
        didSet { needsDisplay = true }
    }
    public var lineBreakMode: NSLineBreakMode {
        get { cell?.lineBreakMode ?? .byClipping }
        set { cell?.lineBreakMode = newValue }
    }

    private var resolvedFont: NSFont { font ?? .systemFont(ofSize: 13) }

    public convenience init(labelWithString value: String) {
        self.init(frame: .zero)
        stringValue = value
        isEditable = false
        isSelectable = false
        drawsBackground = false
        isBordered = false
    }

    public convenience init(wrappingLabelWithString value: String) {
        self.init(labelWithString: value)
        wraps = true
        lineBreakMode = .byWordWrapping
    }

    open override var fittingSize: NSSize { fittingSize(proposedWidth: nil) }

    public func sizeThatFits(_ size: NSSize) -> NSSize {
        let measured = fittingSize(proposedWidth: size.width.isFinite ? max(0, size.width) : nil)
        return NSSize(width: min(measured.width, max(0, size.width)),
                      height: min(measured.height, max(0, size.height)))
    }

    public func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        if let attributedLabel {
            let size = NativeAttributedLine(attributedLabel, defaultFont: resolvedFont, defaultColor: textColor ?? .labelColor).size
            if !attributedLabel.string.isEmpty { return size }
        }
        let width = proposedWidth ?? (preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : nil)
        if let paragraph = paragraphStyle(width: width) {
            let text = Array(stringValue.utf16) + [0]
            let size = text.withUnsafeBufferPointer { craMeasureParagraph($0.baseAddress, paragraph) }
            return NSSize(width: ceil(size.width), height: ceil(size.height))
        }
        let wrapWidth = cell?.wrapsText == true && maximumNumberOfLines != 1 ? width : nil
        let size = measured(stringValue, using: resolvedFont, wrapWidth: wrapWidth)
        let height = maximumLineHeight ?? size.height
        return NSSize(width: size.width, height: min(size.height, height))
    }

    fileprivate func paragraphStyle(width: CGFloat?) -> CraParagraphStyle? {
        guard let hostedParagraph else { return nil }
        return CraParagraphStyle(fontSize: Double(resolvedFont.pointSize),
                                 width: width.map { $0.isFinite ? min(Double(Int32.max), max(0, Double($0))) : -1 } ?? -1,
                                 spacing: min(Double(Int32.max), Double(hostedParagraph.lineSpacing)),
                                 weight: resolvedFont.weight.rawValue, monospaced: resolvedFont.monospaced ? 1 : 0,
                                 lineLimit: Int32(clamping: hostedParagraph.lineLimit))
    }

    fileprivate var maximumLineHeight: CGFloat? {
        guard cell?.wrapsText == true, maximumNumberOfLines > 0 else { return nil }
        return measured("X", using: resolvedFont).height * CGFloat(maximumNumberOfLines)
    }

    open override func hitTest(_ point: NSPoint) -> NSView? {
        isEditable || isSelectable || hostedContextMenu != nil || menu != nil ? super.hitTest(point) : nil
    }
}

extension NSTextField: NativeControlDrawing {
    fileprivate var controlAppearance: ControlAppearance {
        ControlAppearance(text: stringValue, font: resolvedFont, color: textColor ?? .labelColor,
                          truncate: lineBreakMode == .byTruncatingTail || cell?.truncatesLastVisibleLine == true,
                          alignment: alignment, wraps: cell?.wrapsText == true && maximumNumberOfLines != 1)
    }
}

open class NSButtonCell: NSObject {
    public fileprivate(set) weak var controlView: NSView?
    public var title: String {
        didSet {
            controlView?.needsDisplay = true
            controlView?.invalidateAccessibility()
        }
    }

    public init(textCell: String) {
        title = textCell
        super.init()
    }

    @MainActor open func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let button = controlView as? NSButton else { return }
        button.drawDefaultCell(in: cellFrame)
    }
}

open class NSButton: NSControl {
    fileprivate override var defaultTag: Int { -1 }
    public enum BezelStyle {
        case push, regularSquare, rounded, texturedRounded, inline, recessed, roundRect, smallSquare, circular, accessoryBar, accessoryBarAction
    }
    public enum ImagePosition { case noImage, imageOnly }
    public enum ButtonType { case momentaryPushIn, momentaryChange, `switch` }

    public private(set) var buttonType: ButtonType = .momentaryPushIn
    public var state: StateValue = .off { didSet { needsDisplay = true } }
    public func setButtonType(_ type: ButtonType) { buttonType = type; needsDisplay = true }

    public var title: String {
        get { cell?.title ?? "" }
        set { cell?.title = newValue }
    }

    private var storedAttributedTitle: NSAttributedString?
    public var attributedTitle: NSAttributedString {
        get { storedAttributedTitle ?? NSAttributedString(string: title, attributes: [.font: buttonFont]) }
        set {
            storedAttributedTitle = NSAttributedString(attributedString: newValue)
            title = newValue.string
            needsDisplay = true
        }
    }

    public lazy var cell: NSButtonCell? = {
        let cell = NSButtonCell(textCell: "")
        cell.controlView = self
        return cell
    }() {
        didSet {
            guard oldValue !== cell else { return }
            if oldValue?.controlView === self { oldValue?.controlView = nil }
            if let previous = cell?.controlView as? NSButton, previous !== self { previous.cell = nil }
            cell?.controlView = self
            needsDisplay = true
            invalidateAccessibility()
        }
    }
    public var showsTitle = true { didSet { needsDisplay = true } }
    public var bezelStyle: BezelStyle = .push { didSet { needsDisplay = true } }
    public var isBordered = true { didSet { needsDisplay = true } }
    public var image: NSImage? { didSet { needsDisplay = true } }
    public var imagePosition: ImagePosition = .noImage { didSet { needsDisplay = true } }
    public var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    public var isEnabled = true { didSet { needsDisplay = true } }
    public var hasDestructiveAction = false { didSet { needsDisplay = true } }
    public var keyEquivalent = "" { didSet { needsDisplay = true } }
    public var keyEquivalentModifierMask: NSEvent.ModifierFlags = [] { didSet { needsDisplay = true } }
    public weak var target: AnyObject?
    public var action: Selector?

    public convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        frame.size = fittingSize
    }

    public convenience init(image: NSImage, target: AnyObject?, action: Selector?) {
        self.init(title: "Button", target: target, action: action)
        self.image = image
        imagePosition = .imageOnly
        showsTitle = false
        frame.size = fittingSize
    }

    public var font: NSFont? { didSet { needsDisplay = true } }
    private var buttonFont: NSFont { font ?? .systemFont(ofSize: NSFont.systemFontSize(for: controlSize)) }
    private var tracking = false
    private var pressed = false { didSet { if oldValue != pressed { needsDisplay = true } } }

    open override var fittingSize: NSSize {
        if imagePosition == .imageOnly {
            let size = image?.size ?? .zero
            guard isBordered else { return size }
            let bezel: CGFloat
            switch controlSize {
            case .mini: bezel = 16
            case .small: bezel = 20
            case .regular: bezel = 24
            case .large: bezel = 28
            }
            return NSSize(width: bezel + min(bezel, size.width), height: bezel)
        }
        let textSize = measured(showsTitle ? title : "", using: buttonFont)
        if buttonType == .switch {
            return NSSize(width: textSize.width + 20, height: max(15, textSize.height))
        }
        let width = textSize.width + (isBordered ? 20 : 6)
        let height = textSize.height + (isBordered ? 8 : 2)
        return NSSize(width: width, height: height)
    }

    @MainActor open override func draw(_ dirtyRect: NSRect) {
        guard let cell, type(of: cell) == NSButtonCell.self, imagePosition == .imageOnly else { return }
        cell.draw(withFrame: bounds, in: self)
    }

    private var nativeCellDraw: ((NSRect) -> Void)?

    @MainActor fileprivate func drawDefaultCell(in rect: NSRect) {
        if let nativeCellDraw {
            nativeCellDraw(rect)
            return
        }
        drawCellImage(in: rect)
    }

    @MainActor fileprivate func drawCellImage(in rect: NSRect) {
        guard imagePosition == .imageOnly, let image else { return }
        let size = image.size
        let x = rect.midX - size.width / 2
        let y = rect.midY - size.height / 2
        image.draw(in: NSRect(x: x, y: y, width: size.width, height: size.height),
                   tint: isEnabled ? contentTintColor ?? .labelColor : .secondaryLabelColor)
    }

    @MainActor fileprivate func drawCustomCell(_ cell: NSButtonCell, drawingDefault: @escaping (NSRect) -> Void) {
        nativeCellDraw = drawingDefault
        defer { nativeCellDraw = nil }
        cell.draw(withFrame: bounds, in: self)
    }

    @MainActor open override var acceptsFirstResponder: Bool { isEnabled }

    @MainActor open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEnabled, !isHidden, event.type == .keyDown, !keyEquivalent.isEmpty else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option, .function])
        let characters = event.keyCode == 76 ? "\r" : event.charactersIgnoringModifiers ?? event.characters
        guard modifiers == keyEquivalentModifierMask, characters?.lowercased() == keyEquivalent.lowercased() else { return false }
        if !event.isARepeat { performClick(self) }
        return true
    }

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
        guard isEnabled else { return }
        if buttonType == .switch { state = state == .on ? .off : .on }
        if let action {
            _ = MainActor.assumeIsolated { NSApplication.shared.sendAction(action, to: target, from: self) }
        }
    }
}

extension NSButton: NativeControlDrawing {
    fileprivate var controlAppearance: ControlAppearance {
        let nativeButton: CraControlButton
        if buttonType == .switch { nativeButton = state == .on ? CraCheckedCheckbox : CraCheckbox }
        else if !isBordered { nativeButton = CraNotAButton }
        else if keyEquivalent == "\r", keyEquivalentModifierMask.isEmpty { nativeButton = CraDefaultPushButton }
        else { nativeButton = CraPushButton }
        // Win32 draws a native push-button face using its system palette.
        let pushes = nativeButton == CraPushButton || nativeButton == CraDefaultPushButton
        let titleColor: NSColor = hasDestructiveAction ? .systemRed : pushes ? .system(CraLabelInk) : .labelColor
        let disabledColor: NSColor = pushes ? .system(CraSecondaryInk) : .secondaryLabelColor
        let color = isEnabled ? contentTintColor ?? titleColor : disabledColor
        return ControlAppearance(text: showsTitle ? title : "", font: buttonFont, color: color, alignment: buttonType == .switch ? .left : .center,
                                 button: nativeButton, pressed: pressed,
                                 closeIcon: imagePosition == .imageOnly && image?.systemSymbolName == "xmark",
                                 enabled: isEnabled)
    }
}

private func nativeControlPixels(_ rect: NSRect, windowHeight: CGFloat, scale: CGFloat) -> CraControlRect {
    CraControlRect(x: Int32((rect.minX * scale).rounded()), y: Int32(((windowHeight - rect.maxY) * scale).rounded()),
                   width: Int32((rect.width * scale).rounded()), height: Int32((rect.height * scale).rounded()))
}

private func paintNativeControl(_ view: NSView, in dc: UnsafeMutableRawPointer, frame: NSRect, clip: NSRect,
                                opacity: CGFloat, windowHeight: CGFloat, scale: CGFloat) {
    guard opacity > 0, let control = view as? any NativeControlDrawing else { return }
    func pixels(_ rect: NSRect) -> CraControlRect {
        nativeControlPixels(rect, windowHeight: windowHeight, scale: scale)
    }
    let appearance = control.controlAppearance
    func paintDefault(_ textFrame: NSRect) {
        (Array(appearance.text.utf16) + [0]).withUnsafeBufferPointer {
            craPaintControl(dc, pixels(textFrame), pixels(clip), $0.baseAddress, Int32((appearance.font.pointSize * scale).rounded()),
                            appearance.color.nativeRGB, appearance.truncate ? 1 : 0, appearance.alignment.rawValue,
                            appearance.button, appearance.pressed ? 1 : 0, appearance.closeIcon ? 1 : 0,
                            appearance.wraps ? 1 : 0, appearance.font.weight.rawValue, appearance.enabled ? 1 : 0)
        }
    }
    if let field = view as? NSTextField, field.drawsBackground {
        func nativeRect(_ rect: NSRect) -> CraRect {
            let raw = pixels(rect)
            return CraRect(x: Double(raw.x), y: Double(raw.y),
                           width: Double(raw.width), height: Double(raw.height))
        }
        let color = field.backgroundColor ?? .windowBackgroundColor
        let alpha = UInt32((max(0, min(1, color.alphaComponent * opacity)) * 255).rounded())
        craPaintLayer(dc, nativeRect(frame), nativeRect(clip), 0, alpha << 24 | color.nativeRGB, 0, 0)
    }
    if let field = view as? NSTextField,
       field.lineBreakMode == .byTruncatingMiddle || field.lineBreakMode == .byTruncatingHead {
        let value = field.attributedStringValue.fittingLabel(width: frame.width * scale, font: appearance.font,
            color: appearance.color, scale: scale, middle: field.lineBreakMode == .byTruncatingMiddle)
        value.draw(in: dc, frame: pixels(frame), clip: pixels(clip), truncateTail: false, alignment: appearance.alignment)
        return
    }
    if let value = (view as? NSTextField)?.attributedLabel {
        NativeAttributedLine(value, defaultFont: appearance.font, defaultColor: appearance.color, scale: scale)
            .draw(in: dc, frame: pixels(frame), clip: pixels(clip), truncateTail: appearance.truncate,
                  alignment: appearance.alignment)
        return
    }
    if let paragraph = (view as? NSTextField)?.paragraphStyle(width: frame.width) {
        (Array(appearance.text.utf16) + [0]).withUnsafeBufferPointer {
            craPaintParagraph(dc, pixels(frame), pixels(clip), $0.baseAddress, paragraph,
                              Double(scale), appearance.color.nativeRGB, appearance.alignment.rawValue)
        }
        return
    }
    var textFrame = frame
    if let height = (view as? NSTextField)?.maximumLineHeight, height < frame.height {
        textFrame.origin.y = frame.maxY - height
        textFrame.size.height = height
    }
    paintDefault(textFrame)
}

public extension NSWindow {
    /// Renders the controls in device pixels, overlaying their view layers.
    func renderNativeControls(in dc: UnsafeMutableRawPointer, windowHeight: CGFloat, scale: CGFloat) {
        renderNativeControls(in: dc, damage: nil, windowHeight: windowHeight, scale: scale)
    }

    internal func renderNativeControls(in dc: UnsafeMutableRawPointer, damage: NSRect?, windowHeight: CGFloat, scale: CGFloat) {
        renderControls(in: dc, damage: damage, windowHeight: windowHeight, scale: scale) { view, frame, clip, opacity in
            guard opacity > 0, (view as? NSTextField)?.nativeEditor?.isPlaced != true else { return }
            if let button = view as? NSButton {
                guard let cell = button.cell else { return }
                if type(of: cell) != NSButtonCell.self {
                    NSGraphicsContext.paint(button, in: dc, clip: clip, opacity: opacity, windowHeight: windowHeight, scale: scale, customDraw: {
                        button.drawCustomCell(cell) { localFrame in
                            if button.imagePosition == .imageOnly { button.drawCellImage(in: localFrame) }
                            else {
                                paintNativeControl(button, in: dc, frame: button.convert(localFrame, to: nil),
                                                   clip: clip, opacity: opacity, windowHeight: windowHeight, scale: scale)
                            }
                        }
                    })
                    return
                }
                if button.imagePosition == .imageOnly { return }
            }
            paintNativeControl(view, in: dc, frame: frame, clip: clip, opacity: opacity,
                               windowHeight: windowHeight, scale: scale)
        }
    }
}

#if os(Windows)
@MainActor
func paintCachedNativeControl(_ view: NSView, context: CGContext, scale: CGFloat) {
    guard view is any NativeControlDrawing else { return }

    func paint(_ rect: NSRect) {
        guard let size = LayerRasterSize(rect.size, transform: CGAffineTransform(scaleX: scale, y: scale)) else { return }
        let pixels = rasterizeControlBitmap(width: size.width, height: size.height) { dc in
            let frame = NSRect(origin: .zero, size: rect.size)
            paintNativeControl(view, in: dc, frame: frame, clip: frame, opacity: 1,
                               windowHeight: frame.height, scale: scale)
        }
        guard let pixels else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if view.isFlipped {
            context.translateBy(x: 0, y: rect.minY + rect.maxY)
            context.scaleBy(x: 1, y: -1)
        }
        context.drawWindowsBGRA(pixels, width: size.width, height: size.height, in: rect)
    }

    if let button = view as? NSButton {
        guard let cell = button.cell else { return }
        if type(of: cell) != NSButtonCell.self {
            NSGraphicsContext.withCurrent(context, flipped: button.isFlipped) {
                button.drawCustomCell(cell) { localFrame in
                    if button.imagePosition == .imageOnly { button.drawCellImage(in: localFrame) }
                    else { paint(localFrame) }
                }
            }
            return
        }
        if button.imagePosition == .imageOnly { return }
    }
    paint(view.drawnBounds)
}
#endif
