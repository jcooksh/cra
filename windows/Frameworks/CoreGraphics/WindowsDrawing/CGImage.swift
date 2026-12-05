#if os(Windows)
import Foundation

/// An immutable, top-down bitmap with premultiplied BGRA pixels.
public final class CGImage {
    public let width: Int
    public let height: Int
    public let alphaInfo: CGImageAlphaInfo
    public var colorSpace: CGColorSpace? { CGColorSpace(name: CGColorSpace.sRGB) }

    @_spi(WindowsDrawing) public var hasValidWindowsBitmap: Bool {
        width > 0 && height > 0 && width <= 16_777_216 / height && windowsBGRA.count == width * height * 4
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
