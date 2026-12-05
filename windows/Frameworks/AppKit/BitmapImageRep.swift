#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
import Foundation

public enum NSColorSpaceName { case deviceRGB }

public final class NSBitmapImageRep {
    public enum FileType { case png }
    public struct PropertyKey: Hashable { public let rawValue: String }

    let context: CGContext
    public var pixelsWide: Int { context.width }
    public var pixelsHigh: Int { context.height }
    public var bytesPerRow: Int { context.bytesPerRow }
    public var bitmapData: UnsafeMutablePointer<UInt8>? { context.data?.assumingMemoryBound(to: UInt8.self) }

    public convenience init?(data: Data) {
        guard let source = NSImage(data: data)?.windowsBitmap else { return nil }
        self.init(bitmapDataPlanes: nil, pixelsWide: source.width, pixelsHigh: source.height,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)
        // Both buffers use tightly packed, top-down rows and premultiplied alpha.
        // Copy pixels directly so drawing interpolation cannot change samples.
        guard let destination = bitmapData else { return nil }
        source.windowsBGRA.withUnsafeBytes { (bgra: UnsafeRawBufferPointer) in
            for i in stride(from: 0, to: bgra.count, by: 4) {
                destination[i] = bgra[i + 2]
                destination[i + 1] = bgra[i + 1]
                destination[i + 2] = bgra[i]
                destination[i + 3] = bgra[i + 3]
            }
        }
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
        context = bitmap
    }

    public func representation(using type: FileType, properties: [PropertyKey: Any]) -> Data? {
        guard type == .png, properties.isEmpty, let bitmapData else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var size: UInt32 = 0
        guard craEncodeImagePNG(bitmapData, UInt32(pixelsWide), UInt32(pixelsHigh), UInt32(bytesPerRow), &bytes, &size) != 0,
              let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(size), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }
}
#endif
