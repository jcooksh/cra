import Foundation
@_exported import typealias CoreFoundation.CFURL
@_spi(WindowsDrawing) @_exported import CoreGraphics
import CraDrawing

public let kCGImageSourceCreateThumbnailFromImageAlways = "kCGImageSourceCreateThumbnailFromImageAlways"
public let kCGImageSourceThumbnailMaxPixelSize = "kCGImageSourceThumbnailMaxPixelSize"
public let kCGImageSourceCreateThumbnailWithTransform = "kCGImageSourceCreateThumbnailWithTransform"
public let kCGImageDestinationLossyCompressionQuality = "kCGImageDestinationLossyCompressionQuality"

public typealias CFData = NSData
public typealias CFDictionary = [String: Any]
public typealias CFString = String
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
        func headerBytes(maxCount: Int = 32) -> [UInt8] {
            switch self {
            case .bytes(let data):
                return Array(data.prefix(maxCount))
            case .file(let path):
                let trimmed = path.last == 0 ? Array(path.dropLast()) : path
                let filePath = String(decoding: trimmed, as: UTF16.self)
                guard let handle = FileHandle(forReadingAtPath: filePath) else { return [] }
                defer { try? handle.close() }
                let data = (try? handle.read(upToCount: maxCount)) ?? Data()
                return Array(data)
            }
        }
    }

    fileprivate let input: Input
    fileprivate let count: Int
    fileprivate let uti: String?

    fileprivate init(_ input: Input) {
        self.input = input
        count = Int(input.withInput(craWICFrameCount))
        uti = Self.sniffUTI(from: input.headerBytes())
    }

    private static func sniffUTI(from bytes: [UInt8]) -> String? {
        func hasPrefix(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
            guard bytes.count >= offset + prefix.count else { return false }
            for i in 0..<prefix.count where bytes[offset + i] != prefix[i] { return false }
            return true
        }
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if hasPrefix([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "public.png" }
        // JPEG: FF D8 FF
        if hasPrefix([0xFF, 0xD8, 0xFF]) { return "public.jpeg" }
        // GIF: GIF87a or GIF89a
        if hasPrefix([0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) || hasPrefix([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]) {
            return "com.compuserve.gif"
        }
        // WebP: RIFF....WEBP
        if hasPrefix([0x52, 0x49, 0x46, 0x46]) && hasPrefix([0x57, 0x45, 0x42, 0x50], at: 8) {
            return "org.webmproject.webp"
        }
        // ICO / CUR: 00 00 01 00 (count > 0) / 00 00 02 00
        if hasPrefix([0x00, 0x00, 0x01, 0x00]), bytes.count >= 6, (bytes[4] != 0 || bytes[5] != 0) {
            return "com.microsoft.ico"
        }
        if hasPrefix([0x00, 0x00, 0x02, 0x00]), bytes.count >= 6, (bytes[4] != 0 || bytes[5] != 0) {
            return "com.microsoft.cur"
        }
        // BMP: BM (at least 14-byte header)
        if hasPrefix([0x42, 0x4D]), bytes.count >= 14 { return "com.microsoft.bmp" }
        // TIFF: II*\0 or MM\0*
        if hasPrefix([0x49, 0x49, 0x2A, 0x00]) || hasPrefix([0x4D, 0x4D, 0x00, 0x2A]) { return "public.tiff" }
        // ISO BMFF (HEIC/HEIF/AVIF): ....ftyp<brand>
        if hasPrefix([0x66, 0x74, 0x79, 0x70], at: 4), bytes.count >= 12 {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self)
            switch brand {
            case "heic", "heix", "heim", "heis": return "public.heic"
            case "mif1", "msf1": return "public.heif"
            case "avif", "avis": return "public.avif"
            default: break
            }
        }
        // PDF: %PDF-
        if hasPrefix([0x25, 0x50, 0x44, 0x46, 0x2D]) { return "com.adobe.pdf" }
        // PSD: 8BPS
        if hasPrefix([0x38, 0x42, 0x50, 0x53]) { return "com.adobe.photoshop-image" }
        // ICNS: icns
        if hasPrefix([0x69, 0x63, 0x6E, 0x73]) { return "com.apple.icns" }
        // JPEG 2000
        if hasPrefix([0x00, 0x00, 0x00, 0x0C, 0x6A, 0x50, 0x20, 0x20]) || hasPrefix([0xFF, 0x4F, 0xFF, 0x51]) {
            return "public.jpeg-2000"
        }
        return nil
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

public func CGImageSourceGetType(_ isrc: CGImageSource) -> CFString? { isrc.uti }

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
