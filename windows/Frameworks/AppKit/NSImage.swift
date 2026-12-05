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

    private init(pixels: Data, size: NSSize) {
        self.pixels = pixels
        self.size = size
        sourceURL = nil
        systemSymbolName = nil
        accessibilityDescription = nil
    }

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

    public func draw(in rect: NSRect) { draw(in: rect, tint: nil) }

    func draw(in rect: NSRect, tint: NSColor?) {
        guard let context = NSGraphicsContext.current?.cgContext, !rect.isEmpty else { return }
        if var pixels {
            if isTemplate, let color = tint {
                let count = pixels.count
                pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    for index in stride(from: 0, to: count, by: 4) {
                        let alpha = CGFloat(buffer[index + 3]) * color.alpha
                        buffer[index] = UInt8((color.blue * alpha).rounded())
                        buffer[index + 1] = UInt8((color.green * alpha).rounded())
                        buffer[index + 2] = UInt8((color.red * alpha).rounded())
                        buffer[index + 3] = UInt8(alpha.rounded())
                    }
                }
            }
            context.drawWindowsBGRA(pixels, width: Int(size.width), height: Int(size.height), in: rect)
        } else if systemSymbolName == "xmark" {
            let side = min(rect.width, rect.height)
            let arm = side * 0.29
            let path = CGMutablePath()
            path.move(to: NSPoint(x: rect.midX - arm, y: rect.midY - arm))
            path.addLine(to: NSPoint(x: rect.midX + arm, y: rect.midY + arm))
            path.move(to: NSPoint(x: rect.midX + arm, y: rect.midY - arm))
            path.addLine(to: NSPoint(x: rect.midX - arm, y: rect.midY + arm))
            context.saveGState()
            defer { context.restoreGState() }
            context.setStrokeColor((tint ?? .labelColor).cgColor)
            context.setLineWidth(side * 0.15)
            context.setLineCap(.round)
            context.addPath(path)
            context.strokePath()
        }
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
        size = NSSize(width: 12, height: 12)
        #if os(Windows)
        pixels = nil
        #endif
    }
}

#if os(Windows)
extension NSImage: NSPasteboardWriting {
    public convenience init?(pasteboard: NSPasteboard) {
        guard let source = pasteboard.pasteboardItems?.lazy.compactMap(\.image).first,
              let pixels = source.pixels else { return nil }
        self.init(pixels: pixels, size: source.size)
    }

    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        pixels == nil ? [] : [.png, .windowsDIB]
    }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard let pixels else { return nil }
        if type == .windowsDIB {
            return WindowsClipboardBitmap.makeDIB(fromBGRA: pixels, width: Int(size.width), height: Int(size.height))
        }
        guard type == .png else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let encoded = pixels.withUnsafeBytes {
            craEncodeImageBGRA($0.bindMemory(to: UInt8.self).baseAddress, UInt32(size.width), UInt32(size.height),
                               0, 0, &bytes, &length)
        }
        guard encoded != 0, let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(length), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }
}
#endif
