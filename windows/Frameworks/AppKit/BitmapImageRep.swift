#if os(Windows)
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
