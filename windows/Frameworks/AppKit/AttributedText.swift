import Foundation
import CraControls

public enum NSUnderlineStyle: Int { case single = 1 }

public extension NSAttributedString.Key {
    static let underlineStyle = Self("NSUnderline")
}

public extension NSString {
    func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> NSSize {
        NSAttributedString(string: self as String, attributes: attributes).size()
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
            runs.append(CraAttributedRun(offset: offset, length: length, fontPixels: Int32((font.pointSize * scale).rounded()),
                                         weight: font.weight.rawValue, monospaced: font.monospaced ? 1 : 0,
                                         underline: attributes[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue ? 1 : 0,
                                         foregroundARGB: (alpha << 24) | color.nativeRGB))
        }
        self.runs = runs
    }

    var size: NSSize {
        let size = text.withUnsafeBufferPointer { characters in
            runs.withUnsafeBufferPointer { runs in
                craMeasureAttributedLabel(characters.baseAddress, runs.baseAddress, UInt32(runs.count))
            }
        }
        return NSSize(width: CGFloat(size.width), height: CGFloat(size.height))
    }

    func draw(in dc: UnsafeMutableRawPointer, frame: CraControlRect, clip: CraControlRect, truncateTail: Bool,
              alignment: NSTextAlignment) {
        text.withUnsafeBufferPointer { characters in
            runs.withUnsafeBufferPointer { runs in
                craPaintAttributedLabel(dc, frame, clip, characters.baseAddress, runs.baseAddress,
                                        UInt32(runs.count), truncateTail ? 1 : 0, alignment.rawValue)
            }
        }
    }
}

public extension NSAttributedString {
    func size() -> NSSize {
        NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor).size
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
