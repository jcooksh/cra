#if os(Windows)
import Foundation
import CraCoreDrawing

/// An immutable, top-down bitmap with premultiplied BGRA pixels.
public final class CGImage {
    public let width: Int
    public let height: Int
    public let alphaInfo: CGImageAlphaInfo
    public var colorSpace: CGColorSpace? { CGColorSpace(name: CGColorSpace.sRGB) }

    @_spi(WindowsDrawing) public var hasValidWindowsBitmap: Bool {
        width > 0 && height > 0 && width <= 16_777_216 / height && windowsBGRA.count == width * height * 4
    }

    public func cropping(to rect: CGRect) -> CGImage? {
        guard hasValidWindowsBitmap, !rect.isNull, !rect.isEmpty,
              [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy(\.isFinite) else { return nil }
        let crop = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !crop.isEmpty, !crop.isNull else { return nil }
        let outputWidth = Int(crop.width), outputHeight = Int(crop.height)
        let rowBytes = outputWidth * 4
        var pixels = Data(count: rowBytes * outputHeight)
        pixels.withUnsafeMutableBytes { destination in
            windowsBGRA.withUnsafeBytes { source in
                let start = (Int(crop.minY) * width + Int(crop.minX)) * 4
                for row in 0..<outputHeight {
                    destination.baseAddress!.advanced(by: row * rowBytes).copyMemory(
                        from: source.baseAddress!.advanced(by: start + row * width * 4), byteCount: rowBytes)
                }
            }
        }
        return CGImage(width: outputWidth, height: outputHeight, alphaInfo: alphaInfo, windowsBGRA: pixels)
    }

    @_spi(WindowsDrawing) public func applyingGaussianBlur(sigma: CGFloat, opaque: Bool) -> CGImage? {
        guard hasValidWindowsBitmap else { return nil }
        var pixels = windowsBGRA
        let filtered = pixels.withUnsafeMutableBytes { buffer in
            craGraphicsGaussianBlurBGRA(buffer.baseAddress, Int32(width), Int32(height), sigma, opaque ? 1 : 0) != 0
        }
        return filtered ? CGImage(width: width, height: height, alphaInfo: alphaInfo, windowsBGRA: pixels) : nil
    }

    @_spi(WindowsDrawing) public let windowsBGRA: Data

    @_spi(WindowsDrawing)
    public init(width: Int, height: Int, alphaInfo: CGImageAlphaInfo, windowsBGRA: Data) {
        self.width = width
        self.height = height
        self.alphaInfo = alphaInfo
        self.windowsBGRA = windowsBGRA
    }
}
#endif
