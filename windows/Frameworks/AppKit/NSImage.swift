import Foundation
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
#endif

/// An image backed by decoded bitmap pixels or a supported system glyph.
public final class NSImage {
    public let sourceURL: URL?
    public let systemSymbolName: String?
    public var accessibilityDescription: String?
    public var isTemplate = false
    public let size: NSSize

    #if os(Windows)
    private let pixels: Data?

    /// Takes ownership of a buffer allocated by CraDrawing.
    @_spi(WindowsDrawing) public init?(bitmap: CraImagePixels, sourceURL: URL? = nil) {
        guard let pointer = bitmap.pixels else { return nil }
        self.sourceURL = sourceURL
        systemSymbolName = nil
        accessibilityDescription = nil
        size = NSSize(width: Int(bitmap.width), height: Int(bitmap.height))
        pixels = Data(bytesNoCopy: pointer, count: Int(bitmap.width) * Int(bitmap.height) * 4,
                      deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }

    public convenience init?(contentsOf url: URL) {
        guard url.isFileURL, !url.path.utf16.contains(0) else { return nil }
        var bitmap = CraImagePixels()
        guard craDecodeImageFile(Array(url.path.utf16) + [0], &bitmap) != 0 else { return nil }
        self.init(bitmap: bitmap, sourceURL: url)
    }

    public convenience init?(data: Data) {
        guard let count = UInt32(exactly: data.count) else { return nil }
        var bitmap = CraImagePixels()
        let decoded = data.withUnsafeBytes { bytes in
            craDecodeImageData(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), count, &bitmap)
        }
        guard decoded != 0 else { return nil }
        self.init(bitmap: bitmap)
    }

    @_spi(WindowsDrawing) public var windowsBitmap: CGImage? {
        guard let pixels else { return nil }
        return CGImage(width: Int(size.width), height: Int(size.height), alphaInfo: .premultipliedFirst,
                       windowsBGRA: pixels)
    }

    public func gaussianBlurredImage(width: UInt32, sigma: Float) -> NSImage? {
        guard let pixels else { return nil }
        var bitmap = CraImagePixels()
        let rendered = pixels.withUnsafeBytes { bytes in
            craCreateBlurredImage(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                                  UInt32(size.width), UInt32(size.height), width, sigma, &bitmap)
        }
        guard rendered != 0 else { return nil }
        return NSImage(bitmap: bitmap)
    }

    public func draw(in rect: NSRect) {
        guard let pixels, let context = NSGraphicsContext.current else { return }
        context.cgContext.drawWindowsBGRA(pixels, width: Int(size.width), height: Int(size.height), in: rect)
    }
    #else
    public init?(contentsOf url: URL) {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        sourceURL = url
        systemSymbolName = nil
        accessibilityDescription = nil
        size = .zero
    }
    #endif

    public init?(systemSymbolName: String, accessibilityDescription: String?) {
        guard systemSymbolName == "xmark" else { return nil }
        sourceURL = nil
        self.systemSymbolName = systemSymbolName
        self.accessibilityDescription = accessibilityDescription
        size = .zero
        #if os(Windows)
        pixels = nil
        #endif
    }
}
