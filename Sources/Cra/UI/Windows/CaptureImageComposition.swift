import CoreGraphics

enum CaptureImageComposition {
    /// Draw the cached editing sheet over the capture at its original pixel size.
    static func flatten(_ image: CGImage, overlay: CGImage) -> CGImage? {
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: bounds)
        context.draw(overlay, in: bounds)
        return context.makeImage()
    }
}
