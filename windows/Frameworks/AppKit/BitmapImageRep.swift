#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
import Foundation

public enum NSColorSpaceName { case deviceRGB }

public final class NSBitmapImageRep {
    public enum FileType { case png }
    public struct PropertyKey: Hashable { public let rawValue: String }

    private var bitmap: CGContext?
    private var original: CGImage?
    public let pixelsWide: Int
    public let pixelsHigh: Int
    public let bytesPerRow: Int
    public var size: NSSize
    public var bitmapData: UnsafeMutablePointer<UInt8>? { context?.data?.assumingMemoryBound(to: UInt8.self) }

    public var cgImage: CGImage? {
        if let bitmap { return bitmap.makeImage() }
        return original
    }

    var context: CGContext? {
        if let bitmap { return bitmap }
        guard let original,
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8,
                                       bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let destination = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // Swap channels without sampling or changing the top-down row order.
        original.windowsBGRA.withUnsafeBytes { (bgra: UnsafeRawBufferPointer) in
            for offset in stride(from: 0, to: bgra.count, by: 4) {
                destination[offset] = bgra[offset + 2]
                destination[offset + 1] = bgra[offset + 1]
                destination[offset + 2] = bgra[offset]
                destination[offset + 3] = bgra[offset + 3]
            }
        }
        bitmap = context
        self.original = nil
        return context
    }

    public init(cgImage: CGImage) {
        original = cgImage.hasValidWindowsBitmap ? cgImage : nil
        pixelsWide = original?.width ?? 0
        pixelsHigh = original?.height ?? 0
        bytesPerRow = pixelsWide * 4
        size = NSSize(width: pixelsWide, height: pixelsHigh)
    }

    public convenience init?(data: Data) {
        guard let source = NSImage(data: data)?.windowsBitmap else { return nil }
        self.init(cgImage: source)
    }

    public init?(bitmapDataPlanes planes: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
                 pixelsWide: Int, pixelsHigh: Int, bitsPerSample: Int, samplesPerPixel: Int,
                 hasAlpha: Bool, isPlanar: Bool, colorSpaceName: NSColorSpaceName,
                 bytesPerRow: Int, bitsPerPixel: Int) {
        guard bitsPerSample == 8, samplesPerPixel == 4, hasAlpha, !isPlanar, colorSpaceName == .deviceRGB,
              bitsPerPixel == 0 || bitsPerPixel == 32,
              let bitmap = CGContext(data: planes?.pointee.map { UnsafeMutableRawPointer($0) },
                                     width: pixelsWide, height: pixelsHigh, bitsPerComponent: bitsPerSample,
                                     bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.bitmap = bitmap
        self.pixelsWide = pixelsWide
        self.pixelsHigh = pixelsHigh
        self.bytesPerRow = bitmap.bytesPerRow
        size = NSSize(width: pixelsWide, height: pixelsHigh)
    }

    public func representation(using type: FileType, properties: [PropertyKey: Any]) -> Data? {
        guard type == .png, properties.isEmpty else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let encoded: Int32
        if let original {
            encoded = original.windowsBGRA.withUnsafeBytes {
                craEncodeImageBGRA($0.bindMemory(to: UInt8.self).baseAddress, UInt32(pixelsWide), UInt32(pixelsHigh),
                                   0, 0, &bytes, &length)
            }
        } else if let bitmapData {
            encoded = craEncodeImagePNG(bitmapData, UInt32(pixelsWide), UInt32(pixelsHigh),
                                        UInt32(bytesPerRow), &bytes, &length)
        } else {
            return nil
        }
        guard encoded != 0, let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(length), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }
}
#endif
