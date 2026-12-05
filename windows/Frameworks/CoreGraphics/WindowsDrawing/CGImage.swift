#if os(Windows)
import Foundation

/// An immutable, top-down bitmap with premultiplied BGRA pixels.
public final class CGImage {
    public let width: Int
    public let height: Int
    public let alphaInfo: CGImageAlphaInfo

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
