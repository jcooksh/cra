#if os(Windows)
import CraDrawing
import Foundation

/// Renders glyphs from a specific font file without registering it with Windows.
public final class NSPrivateFontGlyphs {
    private let font: OpaquePointer

    public init?(contentsOf url: URL) {
        guard url.isFileURL, !url.path.utf16.contains(0),
              let font = craLoadPrivateFont(Array(url.path.utf16) + [0]) else { return nil }
        self.font = font
    }

    deinit { craReleasePrivateFont(font) }

    public func templateImage(for character: Unicode.Scalar, side: Int) -> NSImage? {
        guard let side = UInt32(exactly: side) else { return nil }
        var pixels = CraImagePixels()
        guard craRenderPrivateFontGlyph(font, character.value, side, &pixels) != 0,
              let image = NSImage(bitmap: pixels) else { return nil }
        image.isTemplate = true
        return image
    }
}
#endif
