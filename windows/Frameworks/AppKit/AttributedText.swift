import Foundation
import CraControls
@_spi(WindowsDrawing) import CoreGraphics

public enum NSUnderlineStyle: Int { case single = 1 }

open class NSParagraphStyle: NSObject, NSCopying {
    fileprivate var _lineBreakMode: NSLineBreakMode = .byWordWrapping
    fileprivate var _alignment: NSTextAlignment = .natural
    fileprivate var _minimumLineHeight: CGFloat = 0
    fileprivate var _maximumLineHeight: CGFloat = 0
    fileprivate var _lineSpacing: CGFloat = 0
    fileprivate var _paragraphSpacing: CGFloat = 0
    fileprivate var _paragraphSpacingBefore: CGFloat = 0
    fileprivate var _lineHeightMultiple: CGFloat = 0
    fileprivate var _headIndent: CGFloat = 0
    fileprivate var _firstLineHeadIndent: CGFloat = 0
    fileprivate var _tailIndent: CGFloat = 0
    fileprivate var _defaultTabInterval: CGFloat = 0
    fileprivate var _hyphenationFactor: Float = 0
    fileprivate var _tighteningFactorForTruncation: Float = 0
    fileprivate var _allowsDefaultTighteningForTruncation = false

    public static var `default`: NSParagraphStyle { NSParagraphStyle() }

    public override init() { super.init() }

    open var lineBreakMode: NSLineBreakMode { _lineBreakMode }
    open var alignment: NSTextAlignment { _alignment }
    open var minimumLineHeight: CGFloat { _minimumLineHeight }
    open var maximumLineHeight: CGFloat { _maximumLineHeight }
    open var lineSpacing: CGFloat { _lineSpacing }
    open var paragraphSpacing: CGFloat { _paragraphSpacing }
    open var paragraphSpacingBefore: CGFloat { _paragraphSpacingBefore }
    open var lineHeightMultiple: CGFloat { _lineHeightMultiple }
    open var headIndent: CGFloat { _headIndent }
    open var firstLineHeadIndent: CGFloat { _firstLineHeadIndent }
    open var tailIndent: CGFloat { _tailIndent }
    open var defaultTabInterval: CGFloat { _defaultTabInterval }
    open var hyphenationFactor: Float { _hyphenationFactor }
    open var tighteningFactorForTruncation: Float { _tighteningFactorForTruncation }
    open var allowsDefaultTighteningForTruncation: Bool { _allowsDefaultTighteningForTruncation }

    fileprivate func copyValues(to target: NSParagraphStyle) {
        target._lineBreakMode = _lineBreakMode
        target._alignment = _alignment
        target._minimumLineHeight = _minimumLineHeight
        target._maximumLineHeight = _maximumLineHeight
        target._lineSpacing = _lineSpacing
        target._paragraphSpacing = _paragraphSpacing
        target._paragraphSpacingBefore = _paragraphSpacingBefore
        target._lineHeightMultiple = _lineHeightMultiple
        target._headIndent = _headIndent
        target._firstLineHeadIndent = _firstLineHeadIndent
        target._tailIndent = _tailIndent
        target._defaultTabInterval = _defaultTabInterval
        target._hyphenationFactor = _hyphenationFactor
        target._tighteningFactorForTruncation = _tighteningFactorForTruncation
        target._allowsDefaultTighteningForTruncation = _allowsDefaultTighteningForTruncation
    }

    open func copy(with zone: NSZone? = nil) -> Any {
        let clone = NSParagraphStyle()
        copyValues(to: clone)
        return clone
    }

    open func mutableCopy(with zone: NSZone? = nil) -> Any {
        let clone = NSMutableParagraphStyle()
        copyValues(to: clone)
        return clone
    }
}

open class NSMutableParagraphStyle: NSParagraphStyle {
    open override var lineBreakMode: NSLineBreakMode {
        get { _lineBreakMode }
        set { _lineBreakMode = newValue }
    }
    open override var alignment: NSTextAlignment {
        get { _alignment }
        set { _alignment = newValue }
    }
    open override var minimumLineHeight: CGFloat {
        get { _minimumLineHeight }
        set { _minimumLineHeight = newValue }
    }
    open override var maximumLineHeight: CGFloat {
        get { _maximumLineHeight }
        set { _maximumLineHeight = newValue }
    }
    open override var lineSpacing: CGFloat {
        get { _lineSpacing }
        set { _lineSpacing = newValue }
    }
    open override var paragraphSpacing: CGFloat {
        get { _paragraphSpacing }
        set { _paragraphSpacing = newValue }
    }
    open override var paragraphSpacingBefore: CGFloat {
        get { _paragraphSpacingBefore }
        set { _paragraphSpacingBefore = newValue }
    }
    open override var lineHeightMultiple: CGFloat {
        get { _lineHeightMultiple }
        set { _lineHeightMultiple = newValue }
    }
    open override var headIndent: CGFloat {
        get { _headIndent }
        set { _headIndent = newValue }
    }
    open override var firstLineHeadIndent: CGFloat {
        get { _firstLineHeadIndent }
        set { _firstLineHeadIndent = newValue }
    }
    open override var tailIndent: CGFloat {
        get { _tailIndent }
        set { _tailIndent = newValue }
    }
    open override var defaultTabInterval: CGFloat {
        get { _defaultTabInterval }
        set { _defaultTabInterval = newValue }
    }
    open override var hyphenationFactor: Float {
        get { _hyphenationFactor }
        set { _hyphenationFactor = newValue }
    }
    open override var tighteningFactorForTruncation: Float {
        get { _tighteningFactorForTruncation }
        set { _tighteningFactorForTruncation = newValue }
    }
    open override var allowsDefaultTighteningForTruncation: Bool {
        get { _allowsDefaultTighteningForTruncation }
        set { _allowsDefaultTighteningForTruncation = newValue }
    }

    open func setParagraphStyle(_ obj: NSParagraphStyle) {
        obj.copyValues(to: self)
    }
}

open class NSTextAttachment: NSObject {
    public var image: NSImage?
    public var bounds: CGRect = .zero
    public var contents: Data?
    public var fileType: String?

    public override init() { super.init() }
}

public extension NSAttributedString.Key {
    static let underlineStyle = Self("NSUnderline")
    static let strikethroughStyle = Self("NSStrikethrough")
    static let kern = Self("NSKern")
    static let paragraphStyle = Self("NSParagraphStyle")
    static let attachment = Self("NSAttachment")
    static let link = Self("NSLink")
    static let shadow = Self("NSShadow")
    static let baselineOffset = Self("NSBaselineOffset")
    static let strokeColor = Self("NSStrokeColor")
    static let strokeWidth = Self("NSStrokeWidth")
}

public extension NSString {
    struct DrawingOptions: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let usesLineFragmentOrigin = Self(rawValue: 1 << 0)
        public static let usesFontLeading = Self(rawValue: 1 << 1)
        public static let usesDeviceMetrics = Self(rawValue: 1 << 3)
        public static let truncatesLastVisibleLine = Self(rawValue: 1 << 5)
    }

    var abbreviatingWithTildeInPath: String {
        let value = self as String
        let home = NSHomeDirectory()
        guard !home.isEmpty else { return value }
        if value == home { return "~" }
        let normalizedHome = home.hasSuffix("/") || home.hasSuffix("\\") ? String(home.dropLast()) : home
        if value.hasPrefix(normalizedHome + "/") || value.hasPrefix(normalizedHome + "\\") {
            return "~" + value.dropFirst(normalizedHome.count)
        }
        return value
    }

    func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> NSSize {
        NSAttributedString(string: self as String, attributes: attributes).size()
    }

    func draw(at point: NSPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(at: point)
    }

    func draw(in rect: NSRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(in: rect)
    }

    func boundingRect(with size: NSSize, options: DrawingOptions = [],
                      attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) -> NSRect {
        NSAttributedString(string: self as String, attributes: attributes)
            .boundingRect(with: size, options: options, context: context)
    }

    func draw(with rect: NSRect, options: DrawingOptions = [],
              attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) {
        NSAttributedString(string: self as String, attributes: attributes)
            .draw(with: rect, options: options, context: context)
    }
}

/// The single-line attributed text used by AppKit's native label drawing.
struct NativeAttributedLine {
    let text: [UInt16]
    let runs: [CraAttributedRun]

    init(_ value: NSAttributedString, defaultFont: NSFont, defaultColor: NSColor, scale: CGFloat = 1) {
        text = Array(value.string.utf16)
        var runs: [CraAttributedRun] = []
        value.enumerateAttributes(in: NSRange(location: 0, length: value.length)) { attributes, range, _ in
            guard let offset = Int32(exactly: range.location), let length = Int32(exactly: range.length), length > 0 else { return }
            let font = attributes[.font] as? NSFont ?? defaultFont
            let color = attributes[.foregroundColor] as? NSColor ?? defaultColor
            let alpha = UInt32((color.alpha * 255).rounded())
            let kern = Float(((attributes[.kern] as? NSNumber)?.doubleValue ?? 0) * scale)
            runs.append(CraAttributedRun(offset: offset, length: length, fontPixels: Int32((font.pointSize * scale).rounded()),
                                         weight: font.weight.rawValue, family: font.nativeFamily,
                                         underline: attributes[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue ? 1 : 0,
                                         strikethrough: attributes[.strikethroughStyle] as? Int == NSUnderlineStyle.single.rawValue ? 1 : 0,
                                         foregroundARGB: (alpha << 24) | color.nativeRGB,
                                         kern: kern.isFinite ? kern : 0))
        }
        self.runs = runs
    }

    var size: NSSize {
        if runs.contains(where: { $0.kern != 0 }) { return drawingSize }
        let size = text.withUnsafeBufferPointer { characters in
            runs.withUnsafeBufferPointer { runs in
                craMeasureAttributedLabel(characters.baseAddress, runs.baseAddress, UInt32(runs.count))
            }
        }
        return NSSize(width: CGFloat(size.width), height: CGFloat(size.height))
    }

    var drawingSize: NSSize {
        guard let textCount = UInt32(exactly: text.count), let runCount = UInt32(exactly: runs.count),
              textCount > 0, runCount > 0 else { return .zero }
        let metrics = text.withUnsafeBufferPointer { text in
            runs.withUnsafeBufferPointer { runs in
                craMeasureLayerText(text.baseAddress, textCount, runs.baseAddress, runCount)
            }
        }
        return NSSize(width: CGFloat(metrics.width), height: CGFloat(metrics.height))
    }

    func draw(in dc: UnsafeMutableRawPointer, frame: CraControlRect, clip: CraControlRect, truncateTail: Bool,
              alignment: NSTextAlignment) {
        if runs.contains(where: { $0.kern != 0 }),
           let mode = CATextLayerAlignmentMode(rawValue: alignment.rawValue),
           let size = LayerRasterSize(CGSize(width: CGFloat(frame.width), height: min(CGFloat(frame.height), drawingSize.height)),
                                      transform: .identity),
           let pixels = raster(size: size, alignment: mode, truncateTail: truncateTail, wraps: false) {
            let y = Int(frame.y) + (Int(frame.height) - size.height) / 2
            let destination = CGRect(x: Int(frame.x), y: y, width: size.width, height: size.height)
            let clipping = CGRect(x: Int(clip.x), y: Int(clip.y), width: Int(clip.width), height: Int(clip.height))
            let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: destination.minY + destination.maxY)
            if WindowsCoreGraphics.draw(in: dc, clip: clipping.intersection(destination), transform: flip, { context in
                context.drawWindowsBGRA(pixels, width: size.width, height: size.height, in: destination)
            }) { return }
        }
        text.withUnsafeBufferPointer { characters in
            runs.withUnsafeBufferPointer { runs in
                craPaintAttributedLabel(dc, frame, clip, characters.baseAddress, runs.baseAddress,
                                        UInt32(runs.count), truncateTail ? 1 : 0, alignment.rawValue)
            }
        }
    }

    func raster(size: LayerRasterSize, alignment: CATextLayerAlignmentMode, truncateTail: Bool, wraps: Bool) -> Data? {
        guard let textCount = UInt32(exactly: text.count), let runCount = UInt32(exactly: runs.count),
              textCount > 0, runCount > 0 else { return nil }
        var pixels = Data(count: size.width * size.height * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            text.withUnsafeBufferPointer { text in
                runs.withUnsafeBufferPointer { runs in
                    craRasterizeLayerText(buffer.bindMemory(to: UInt8.self).baseAddress, UInt32(size.width), UInt32(size.height),
                                          text.baseAddress, textCount, runs.baseAddress, runCount, alignment.rawValue,
                                          truncateTail ? 1 : 0, wraps ? 1 : 0)
                }
            }
        }
        return rendered != 0 ? pixels : nil
    }
}

public extension NSAttributedString {
    struct DocumentReadingOptionKey: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let documentType = Self("DocumentType")
        public static let characterEncoding = Self("CharacterEncoding")
    }

    struct DocumentAttributeKey: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let documentType = Self("DocumentType")
        public static let characterEncoding = Self("CharacterEncoding")
    }

    struct DocumentType: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let plain = Self("NSPlainText")
        public static let rtf = Self("NSRTF")
        public static let rtfd = Self("NSRTFD")
        public static let html = Self("NSHTML")
    }

    convenience init(attachment: NSTextAttachment) {
        self.init(string: "\u{FFFC}", attributes: [.attachment: attachment])
    }

    convenience init(data: Data, options: [DocumentReadingOptionKey: Any] = [:],
                     documentAttributes dict: UnsafeMutablePointer<NSDictionary?>? = nil) throws {
        let encodingRaw = options[.characterEncoding] as? UInt ?? String.Encoding.utf8.rawValue
        let encoding = String.Encoding(rawValue: encodingRaw)
        var text = String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
        if (options[.documentType] as? DocumentType) == .html {
            text = text.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        }
        self.init(string: text)
    }

    func rtf(from range: NSRange, documentAttributes dict: [DocumentAttributeKey: Any] = [:]) -> Data? {
        let clamped = NSIntersectionRange(range, NSRange(location: 0, length: length))
        let text = attributedSubstring(from: clamped).string
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
            .replacingOccurrences(of: "\n", with: "\\par\n")
        return "{\\rtf1\\ansi \(escaped)}".data(using: .utf8)
    }

    func rtfd(from range: NSRange, documentAttributes dict: [DocumentAttributeKey: Any] = [:]) -> Data? {
        rtf(from: range, documentAttributes: dict)
    }

    func size() -> NSSize {
        NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor).drawingSize
    }

    func boundingRect(with size: NSSize, options: NSString.DrawingOptions = [], context: Any? = nil) -> NSRect {
        guard length > 0 else { return .zero }
        let attrs = attributes(at: 0, effectiveRange: nil)
        let font = attrs[.font] as? NSFont ?? .systemFont(ofSize: 13)
        let para = attrs[.paragraphStyle] as? NSParagraphStyle
        let lineHeight = max(para?.minimumLineHeight ?? 0, font.ascender - font.descender + font.leading)
        let wraps = options.contains(.usesLineFragmentOrigin) && size.width.isFinite && size.width > 0
        if wraps {
            let paragraph = CraParagraphStyle(
                fontSize: Double(font.pointSize),
                width: min(Double(Int32.max), max(1, Double(size.width))),
                spacing: Double(para?.lineSpacing ?? 0),
                weight: font.weight.rawValue,
                monospaced: font.monospaced ? 1 : 0,
                lineLimit: 0
            )
            let utf16 = Array(string.utf16) + [0]
            let measured = utf16.withUnsafeBufferPointer { craMeasureParagraph($0.baseAddress, paragraph) }
            let height = max(CGFloat(measured.height), lineHeight)
            let clampedHeight = size.height > 0 && size.height.isFinite ? min(height, size.height) : height
            return NSRect(x: 0, y: 0, width: min(CGFloat(measured.width), size.width), height: clampedHeight)
        }
        let single = self.size()
        return NSRect(x: 0, y: 0, width: single.width, height: max(single.height, lineHeight))
    }

    func draw(in rect: NSRect) {
        draw(with: rect, options: [.usesLineFragmentOrigin], context: nil)
    }

    func draw(with rect: NSRect, options: NSString.DrawingOptions = [], context: Any? = nil) {
        guard length > 0, !rect.isEmpty,
              rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              let graphics = NSGraphicsContext.current else { return }
        let cg = graphics.cgContext
        let transform = cg.ctm
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        guard scale.isFinite, scale > 0 else { return }
        let attrs = attributes(at: 0, effectiveRange: nil)
        let para = attrs[.paragraphStyle] as? NSParagraphStyle
        let alignment = CATextLayerAlignmentMode(rawValue: (para?.alignment ?? .left).rawValue) ?? .left
        let wraps = options.contains(.usesLineFragmentOrigin)
        let truncate = options.contains(.truncatesLastVisibleLine) || para?.lineBreakMode == .byTruncatingTail
        let line = NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor, scale: scale)
        let targetSize = NSSize(width: rect.width * scale, height: min(rect.height, boundingRect(with: rect.size, options: options).height) * scale)
        guard let rasterSize = LayerRasterSize(targetSize, transform: .identity),
              let pixels = line.raster(size: rasterSize, alignment: alignment, truncateTail: truncate, wraps: wraps) else { return }
        let bounds = NSRect(origin: rect.origin, size: NSSize(width: CGFloat(rasterSize.width) / scale, height: CGFloat(rasterSize.height) / scale))
        cg.saveGState()
        defer { cg.restoreGState() }
        if graphics.isFlipped {
            cg.translateBy(x: 0, y: bounds.minY + bounds.maxY)
            cg.scaleBy(x: 1, y: -1)
        }
        cg.drawWindowsBGRA(pixels, width: rasterSize.width, height: rasterSize.height, in: bounds)
    }

    func draw(at point: NSPoint) {
        guard length > 0, point.x.isFinite, point.y.isFinite,
              let graphics = NSGraphicsContext.current else { return }
        let context = graphics.cgContext
        let transform = context.ctm
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        guard scale.isFinite, scale > 0 else { return }
        let line = NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor, scale: scale)
        let measuredSize = line.drawingSize
        guard let size = LayerRasterSize(measuredSize, transform: .identity),
              let pixels = line.raster(size: size, alignment: .left, truncateTail: false, wraps: false) else { return }
        let bounds = NSRect(origin: point, size: NSSize(width: CGFloat(size.width) / scale, height: CGFloat(size.height) / scale))
        context.saveGState()
        defer { context.restoreGState() }
        if graphics.isFlipped {
            context.translateBy(x: 0, y: bounds.minY + bounds.maxY)
            context.scaleBy(x: 1, y: -1)
        }
        context.drawWindowsBGRA(pixels, width: size.width, height: size.height, in: bounds)
    }
}

extension NSAttributedString {
    /// Preserve whole characters, original attributes and the unabridged value of a clipped label.
    func fittingLabel(width: CGFloat, font: NSFont, color: NSColor, scale: CGFloat, middle: Bool) -> NativeAttributedLine {
        let full = NativeAttributedLine(self, defaultFont: font, defaultColor: color, scale: scale)
        guard length > 0, full.size.width > width else { return full }
        var offsets = [0]
        var offset = 0
        for character in string {
            offset += String(character).utf16.count
            offsets.append(offset)
        }

        func line(keeping count: Int) -> NativeAttributedLine {
            let prefix = middle ? (count + 1) / 2 : 0
            let suffix = count - prefix
            let start = offsets[offsets.count - 1 - suffix]
            let output = NSMutableAttributedString(attributedString: attributedSubstring(from: NSRange(location: 0, length: offsets[prefix])))
            let ellipsis = attributes(at: min(offsets[prefix], length - 1), effectiveRange: nil)
            output.append(NSAttributedString(string: "…", attributes: ellipsis))
            output.append(attributedSubstring(from: NSRange(location: start, length: length - start)))
            return NativeAttributedLine(output, defaultFont: font, defaultColor: color, scale: scale)
        }

        var best = line(keeping: 0)
        guard best.size.width <= width else {
            return NativeAttributedLine(NSAttributedString(string: ""), defaultFont: font, defaultColor: color, scale: scale)
        }
        var low = 1
        var high = offsets.count - 2
        while low <= high {
            let count = (low + high) / 2
            let candidate = line(keeping: count)
            if candidate.size.width <= width {
                best = candidate
                low = count + 1
            } else {
                high = count - 1
            }
        }
        return best
    }
}
