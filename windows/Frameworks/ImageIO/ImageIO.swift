import Foundation
@_spi(WindowsDrawing) @_exported import CoreGraphics
import CraDrawing

public let kCGImageSourceCreateThumbnailFromImageAlways = "kCGImageSourceCreateThumbnailFromImageAlways"
public let kCGImageSourceThumbnailMaxPixelSize = "kCGImageSourceThumbnailMaxPixelSize"
public let kCGImageSourceCreateThumbnailWithTransform = "kCGImageSourceCreateThumbnailWithTransform"
public let kCGImageDestinationLossyCompressionQuality = "kCGImageDestinationLossyCompressionQuality"

public final class CGImageSource {
    fileprivate let path: [UInt16]

    fileprivate init(path: [UInt16]) {
        self.path = path
    }
}

public func CGImageSourceCreateWithURL(_ url: URL, _ options: [String: Any]?) -> CGImageSource? {
    guard url.isFileURL, !url.path.utf16.contains(0) else { return nil }
    let path = Array(url.path.utf16) + [0]
    return craIsWICImageFile(path) != 0 ? CGImageSource(path: path) : nil
}

public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int,
                                                _ options: [String: Any]?) -> CGImage? {
    // The current image consumers request a thumbnail generated from the full frame.
    guard options?[kCGImageSourceCreateThumbnailFromImageAlways] as? Bool == true,
          let frame = UInt32(exactly: index),
          let maxPixels = options?[kCGImageSourceThumbnailMaxPixelSize] as? Int, maxPixels > 0 else { return nil }
    let side = UInt32(clamping: maxPixels)
    let oriented = options?[kCGImageSourceCreateThumbnailWithTransform] as? Bool == true
    var bitmap = CraImagePixels()
    var hasAlpha: Int32 = 0
    guard craDecodeWICThumbnail(source.path, frame, side, oriented ? 1 : 0, &bitmap, &hasAlpha) != 0,
          let pointer = bitmap.pixels else { return nil }
    let width = Int(bitmap.width), height = Int(bitmap.height)
    let data = Data(bytesNoCopy: pointer, count: width * height * 4,
                    deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    return CGImage(width: width, height: height, alphaInfo: hasAlpha != 0 ? .premultipliedFirst : .noneSkipFirst,
                   windowsBGRA: data)
}

public final class CGImageDestination {
    fileprivate let data: NSMutableData
    fileprivate let jpeg: Bool
    fileprivate var pending: (image: CGImage, quality: Float)?
    fileprivate var invalid = false

    fileprivate init(data: NSMutableData, jpeg: Bool) {
        self.data = data
        self.jpeg = jpeg
    }
}

public func CGImageDestinationCreateWithData(_ data: NSMutableData, _ type: String, _ count: Int,
                                             _ options: [String: Any]?) -> CGImageDestination? {
    guard count == 1, type == "public.jpeg" || type == "public.png" else { return nil }
    return CGImageDestination(data: data, jpeg: type == "public.jpeg")
}

public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ options: [String: Any]?) {
    guard !destination.invalid else { return }
    guard destination.pending == nil else {
        destination.pending = nil
        destination.invalid = true
        return
    }
    let quality = options?[kCGImageDestinationLossyCompressionQuality] as? Double ?? 0.9
    destination.pending = (image, Float(quality))
}

public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool {
    guard !destination.invalid, let (image, quality) = destination.pending else { return false }
    destination.invalid = true
    destination.pending = nil
    guard let width = UInt32(exactly: image.width), let height = UInt32(exactly: image.height),
          width > 0, height > 0, width <= 16_777_216 / height,
          image.windowsBGRA.count == Int(width) * Int(height) * 4 else { return false }
    var encoded: UnsafeMutablePointer<UInt8>?
    var count: UInt32 = 0
    let result = image.windowsBGRA.withUnsafeBytes { pixels in
        craEncodeImageBGRA(pixels.baseAddress?.assumingMemoryBound(to: UInt8.self), width, height,
                           destination.jpeg ? 1 : 0, quality, &encoded, &count)
    }
    guard result != 0, let encoded else { return false }
    defer { craFreeImageBuffer(encoded) }
    destination.data.append(encoded, length: Int(count))
    return true
}
