import Foundation
import CraControls
@_spi(WindowsDrawing) import CoreGraphics

public enum NSUnderlineStyle: Int { case single = 1 }

public extension NSAttributedString.Key {
    static let underlineStyle = Self("NSUnderline")
    static let strikethroughStyle = Self("NSStrikethrough")
    static let kern = Self("NSKern")
}

public extension NSString {
    func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> NSSize {
        NSAttributedString(string: self as String, attributes: attributes).size()
    }

    func draw(at point: NSPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(at: point)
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
    func size() -> NSSize {
        NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor).drawingSize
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
