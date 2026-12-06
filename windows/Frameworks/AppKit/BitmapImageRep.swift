#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
import Foundation

public enum NSColorSpaceName { case deviceRGB }

public enum NSColorRenderingIntent: Int, Sendable {
    case `default` = 0
    case absoluteColorimetric = 1
    case relativeColorimetric = 2
    case perceptual = 3
    case saturation = 4
}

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

    public func converting(to targetSpace: NSColorSpace, renderingIntent: NSColorRenderingIntent) -> NSBitmapImageRep? {
        self
    }

    public func colorAt(x: Int, y: Int) -> NSColor? {
        guard x >= 0, x < pixelsWide, y >= 0, y < pixelsHigh else { return nil }
        if let original {
            let offset = (y * pixelsWide + x) * 4
            guard offset + 3 < original.windowsBGRA.count else { return nil }
            let b = CGFloat(original.windowsBGRA[offset]) / 255
            let g = CGFloat(original.windowsBGRA[offset + 1]) / 255
            let r = CGFloat(original.windowsBGRA[offset + 2]) / 255
            let a = CGFloat(original.windowsBGRA[offset + 3]) / 255
            if a > 0 { return NSColor(red: min(1, r / a), green: min(1, g / a), blue: min(1, b / a), alpha: a) }
            return NSColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        guard let data = bitmapData else { return nil }
        let offset = y * bytesPerRow + x * 4
        let r = CGFloat(data[offset]) / 255
        let g = CGFloat(data[offset + 1]) / 255
        let b = CGFloat(data[offset + 2]) / 255
        let a = CGFloat(data[offset + 3]) / 255
        if a > 0 { return NSColor(red: min(1, r / a), green: min(1, g / a), blue: min(1, b / a), alpha: a) }
        return NSColor(red: 0, green: 0, blue: 0, alpha: 0)
    }

    @discardableResult
    public func draw(in dstSpacePortionRect: NSRect, from srcSpacePortionRect: NSRect,
                     operation op: NSCompositingOperation, fraction requestedAlpha: CGFloat,
                     respectFlipped respectContextIsFlipped: Bool, hints: [NSImageHintKey: Any]?) -> Bool {
        guard let image = cgImage else { return false }
        let wrapped = NSImage(cgImage: image, size: size)
        wrapped.draw(in: dstSpacePortionRect, from: srcSpacePortionRect, operation: op,
                     fraction: requestedAlpha, respectFlipped: respectContextIsFlipped, hints: hints)
        return true
    }
}
#endif
