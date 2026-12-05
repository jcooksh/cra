import Foundation
@_spi(WindowsDrawing) @_exported import CoreGraphics
import CraDrawing

public let kCGImageSourceCreateThumbnailFromImageAlways = "kCGImageSourceCreateThumbnailFromImageAlways"
public let kCGImageSourceThumbnailMaxPixelSize = "kCGImageSourceThumbnailMaxPixelSize"
public let kCGImageSourceCreateThumbnailWithTransform = "kCGImageSourceCreateThumbnailWithTransform"
public let kCGImageDestinationLossyCompressionQuality = "kCGImageDestinationLossyCompressionQuality"

public typealias CFData = NSData
public typealias CFDictionary = [String: Any]
public typealias CFString = String
public typealias CFURL = URL
public let kCGImageSourceShouldCacheImmediately = "kCGImageSourceShouldCacheImmediately"
public let kCGImagePropertyPixelWidth = "kCGImagePropertyPixelWidth"
public let kCGImagePropertyPixelHeight = "kCGImagePropertyPixelHeight"

public final class CGImageSource {
    fileprivate enum Input {
        case file([UInt16])
        case bytes(Data)

        func withInput<T>(_ body: (CraWICInput) -> T) -> T {
            switch self {
            case .file(let path):
                return path.withUnsafeBufferPointer { body(CraWICInput(path: $0.baseAddress, bytes: nil, byteCount: 0)) }
            case .bytes(let data):
                return data.withUnsafeBytes {
                    body(CraWICInput(path: nil, bytes: $0.bindMemory(to: UInt8.self).baseAddress, byteCount: UInt32($0.count)))
                }
            }
        }
    }

    fileprivate let input: Input
    fileprivate let count: Int

    fileprivate init(_ input: Input) {
        self.input = input
        count = Int(input.withInput(craWICFrameCount))
    }

    fileprivate func image(at index: Int, maxSide: UInt32, oriented: Bool) -> CGImage? {
        guard (0..<count).contains(index) else { return nil }
        var bitmap = CraImagePixels()
        var hasAlpha: Int32 = 0
        guard input.withInput({ craDecodeWICFrame($0, UInt32(index), maxSide, oriented ? 1 : 0, &bitmap, &hasAlpha) }) != 0,
              let pixels = bitmap.pixels else { return nil }
        let width = Int(bitmap.width), height = Int(bitmap.height)
        let data = Data(bytesNoCopy: pixels, count: width * height * 4,
                        deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
        return CGImage(width: width, height: height, alphaInfo: hasAlpha != 0 ? .premultipliedFirst : .noneSkipFirst,
                       windowsBGRA: data)
    }
}

public func CGImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?) -> CGImageSource? {
    guard UInt32(exactly: data.length) != nil else { return nil }
    return CGImageSource(.bytes(data as Data))
}

public func CGImageSourceCreateWithURL(_ url: URL, _ options: CFDictionary?) -> CGImageSource? {
    guard url.isFileURL, !url.path.utf16.contains(0) else { return nil }
    let source = CGImageSource(.file(Array(url.path.utf16) + [0]))
    return source.count > 0 ? source : nil
}

public func CGImageSourceGetCount(_ source: CGImageSource) -> Int { source.count }

public func CGImageSourceCopyPropertiesAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CFDictionary? {
    guard (0..<source.count).contains(index) else { return nil }
    var width: UInt32 = 0, height: UInt32 = 0
    guard source.input.withInput({ craWICFrameSize($0, UInt32(index), &width, &height) }) != 0 else { return nil }
    return [kCGImagePropertyPixelWidth: Int(width), kCGImagePropertyPixelHeight: Int(height)]
}

public func CGImageSourceCreateImageAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    source.image(at: index, maxSide: 0, oriented: false)
}

public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    guard options?[kCGImageSourceCreateThumbnailFromImageAlways] as? Bool == true,
          let maxPixels = options?[kCGImageSourceThumbnailMaxPixelSize] as? Int, maxPixels > 0 else { return nil }
    return source.image(at: index, maxSide: UInt32(clamping: maxPixels),
                        oriented: options?[kCGImageSourceCreateThumbnailWithTransform] as? Bool == true)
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
