import Foundation
import CraControls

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

    func draw(in dc: UnsafeMutableRawPointer, frame: CraControlRect, clip: CraControlRect, truncateTail: Bool) {
        text.withUnsafeBufferPointer { characters in
            runs.withUnsafeBufferPointer { runs in
                craPaintAttributedLabel(dc, frame, clip, characters.baseAddress, runs.baseAddress,
                                        UInt32(runs.count), truncateTail ? 1 : 0)
            }
        }
    }
}

public extension NSAttributedString {
    func size() -> NSSize {
        NativeAttributedLine(self, defaultFont: .systemFont(ofSize: 13), defaultColor: .labelColor).size
    }
}
