import Foundation
@_spi(WindowsDrawing) import CoreGraphics

public let kCTFontVariationAttribute: String = "NSCTFontVariationAttribute"

public struct CTLineBoundsOptions: OptionSet, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let excludeTypographicLeading = Self(rawValue: 1 << 0)
    public static let excludeTypographicShifts = Self(rawValue: 1 << 1)
    public static let useHangingPunctuation = Self(rawValue: 1 << 2)
    public static let useGlyphPathBounds = Self(rawValue: 1 << 3)
    public static let useOpticalBounds = Self(rawValue: 1 << 4)
    public static let includeLanguageExtents = Self(rawValue: 1 << 5)
}

public final class CTLine {
    let attributedString: NSAttributedString

    init(_ attributedString: NSAttributedString) {
        self.attributedString = NSAttributedString(attributedString: attributedString)
    }

    var metrics: (ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
        guard attributedString.length > 0 else { return (0, 0, 0) }
        let defaultFont = NSFont.systemFont(ofSize: 13)
        var maxAscent: CGFloat = 0
        var minDescent: CGFloat = 0
        var maxLeading: CGFloat = 0
        attributedString.enumerateAttributes(in: NSRange(location: 0, length: attributedString.length)) { attributes, range, _ in
            guard range.length > 0 else { return }
            let font = attributes[.font] as? NSFont ?? defaultFont
            maxAscent = max(maxAscent, font.ascender)
            minDescent = min(minDescent, font.descender)
            maxLeading = max(maxLeading, max(0, font.leading))
        }
        return (maxAscent, minDescent, maxLeading)
    }
}

public func CTLineCreateWithAttributedString(_ attrString: NSAttributedString) -> CTLine {
    CTLine(attrString)
}

public func CTLineGetBoundsWithOptions(_ line: CTLine, _ options: CTLineBoundsOptions) -> CGRect {
    guard line.attributedString.length > 0 else { return .zero }
    let measured = NativeAttributedLine(line.attributedString, defaultFont: .systemFont(ofSize: 13),
                                        defaultColor: .labelColor).drawingSize
    let m = line.metrics
    let bottom = min(0, m.descent)
    let leadingExtra = (options.contains(.excludeTypographicLeading) || options.contains(.useGlyphPathBounds)) ? 0 : m.leading
    let height = max(measured.height, m.ascent - bottom + leadingExtra)
    return CGRect(x: 0, y: bottom, width: measured.width, height: height)
}

public func CTLineDraw(_ line: CTLine, _ context: CGContext) {
    guard line.attributedString.length > 0 else { return }
    let position = context.textPosition
    guard position.x.isFinite, position.y.isFinite else { return }
    let transform = context.ctm
    let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
    guard scale.isFinite, scale > 0 else { return }
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let nativeLine = NativeAttributedLine(line.attributedString, defaultFont: .systemFont(ofSize: 13),
                                          defaultColor: .black, scale: scale)
    let measuredSize = nativeLine.drawingSize
    guard let rasterSize = LayerRasterSize(measuredSize, transform: .identity),
          let pixels = nativeLine.raster(size: rasterSize, alignment: .left, truncateTail: false, wraps: false) else {
        return
    }
    let width = CGFloat(rasterSize.width) / scale
    let height = CGFloat(rasterSize.height) / scale
    let drawRect = CGRect(x: position.x, y: position.y + bounds.minY, width: width, height: height)
    context.saveGState()
    defer { context.restoreGState() }
    if context.textMatrix != .identity {
        context.concatenate(context.textMatrix)
    }
    context.drawWindowsBGRA(pixels, width: rasterSize.width, height: rasterSize.height, in: drawRect)
    context.textPosition = CGPoint(x: position.x + bounds.width, y: position.y)
}
