import AppKit
import Foundation

@MainActor
func checkIconPixels(originalIcon: URL) -> [(Bool, String)] {
    let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    let translucentGreen = CGColor(red: 0, green: 1, blue: 0, alpha: 0.5)

    func bitmap(width: Int, height: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                         bytesPerRow: 0, bitsPerPixel: 0)
    }

    func makeSource(width: Int, height: Int, _ draw: (CGContext) -> Void) -> NSImage? {
        guard let rep = bitmap(width: width, height: height), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        draw(context.cgContext)
        return rep.representation(using: .png, properties: [:]).flatMap(NSImage.init(data:))
    }

    func pixels(_ png: Data?) -> NSBitmapImageRep? {
        guard let png, let rep = NSBitmapImageRep(data: png),
              rep.pixelsWide == 512, rep.pixelsHigh == 512 else { return nil }
        return rep
    }

    let rgba: [UInt8] = [255, 0, 0, 255, 0, 0, 127, 127, 0, 255, 0, 255, 0, 0, 0, 0]
    guard let sample = bitmap(width: 2, height: 2), let input = sample.bitmapData else {
        return [(false, "create bitmap round-trip fixture")]
    }
    for (i, byte) in rgba.enumerated() { input[i] = byte }
    let copy = sample.representation(using: .png, properties: [:]).flatMap(NSBitmapImageRep.init(data:))
    let exactSamples = copy?.pixelsWide == 2 && copy?.pixelsHigh == 2 &&
        copy?.bitmapData.map { Array(UnsafeBufferPointer(start: $0, count: rgba.count)) } == rgba

    // An opaque, non-square source with distinct top and bottom rows.
    let opaque = makeSource(width: 96, height: 48) { context in
        context.setFillColor(blue)
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 48))
        context.setFillColor(red)
        context.fill(CGRect(x: 0, y: 24, width: 96, height: 24))
    }
    // The visible mark sits far from the source center. Its translucent patch
    // checks premultiplied alpha after rendering, encoding and decoding again.
    let cutout = makeSource(width: 160, height: 96) { context in
        context.setFillColor(blue)
        context.fill(CGRect(x: 8, y: 52, width: 48, height: 32))
        context.setFillColor(red)
        context.fill(CGRect(x: 8, y: 68, width: 48, height: 16))
        context.setBlendMode(.clear)
        context.fill(CGRect(x: 18, y: 64, width: 12, height: 8))
        context.setBlendMode(.normal)
        context.setFillColor(translucentGreen)
        context.fill(CGRect(x: 18, y: 64, width: 12, height: 8))
    }
    guard let original = NSImage(contentsOfFile: originalIcon.path), let opaque, let cutout,
          let outer = bitmap(width: 4, height: 4), let outerContext = NSGraphicsContext(bitmapImageRep: outer) else {
        return [(false, "decode original icon and create opaque and cutout fixtures")]
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = outerContext
    outerContext.imageInterpolation = .low
    guard let opaquePixels = pixels(AppIconManager.iconPNG(from: opaque)), let tile = opaquePixels.bitmapData,
          let cutoutPixels = pixels(AppIconManager.iconPNG(from: cutout)), let mark = cutoutPixels.bitmapData,
          let bundledPixels = pixels(AppIconManager.iconPNG(from: original)), let bundled = bundledPixels.bitmapData else {
        return [(false, "original iconPNG encodes all fixtures as 512 by 512 PNGs")]
    }

    func channel(_ data: UnsafePointer<UInt8>, _ x: Int, _ y: Int, _ component: Int) -> Int {
        Int(data[(y * 512 + x) * 4 + component])
    }
    func alpha(_ data: UnsafePointer<UInt8>, _ x: Int, _ y: Int) -> Int { channel(data, x, y, 3) }
    func opaqueBox(_ data: UnsafePointer<UInt8>) -> NSRect {
        var minX = 512, minY = 512, maxX = -1, maxY = -1
        for y in 0..<512 {
            for x in 0..<512 where alpha(data, x, y) > 127 {
                minX = min(x, minX)
                minY = min(y, minY)
                maxX = max(x, maxX)
                maxY = max(y, maxY)
            }
        }
        guard maxX >= minX else { return .zero }
        return NSRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
    let cutoutBox = opaqueBox(mark)
    let originalBox = opaqueBox(bundled)
    return [
        (exactSamples, "native bitmap decode preserves premultiplied RGBA bytes and row order"),
        (NSBitmapImageRep(data: Data([0, 1, 2])) == nil && NSImage(contentsOfFile: "") == nil,
         "invalid file and image data produce no image representation"),
        (original.size == NSSize(width: 512, height: 512) && opaque.size == NSSize(width: 96, height: 48) &&
            cutout.size == NSSize(width: 160, height: 96), "WIC decodes original file and in-memory fixtures at their native sizes"),
        (alpha(tile, 51, 51) == 0 && alpha(tile, 256, 52) > 240 && alpha(tile, 256, 30) == 0 &&
            channel(tile, 256, 160, 0) > 240 && channel(tile, 256, 350, 2) > 240,
         "original opaque path fills the 412-pixel rounded tile without flipping its rows"),
        ((407...417).contains(cutoutBox.width) && (269...282).contains(cutoutBox.height) &&
            abs(cutoutBox.midX - 256) < 4 && abs(cutoutBox.midY - 256) < 4 &&
            channel(mark, 256, 180, 0) > 235 && channel(mark, 256, 330, 2) > 235,
         "original cutout path centers the \(cutoutBox) mark with its original aspect ratio and row orientation"),
        ((120...136).contains(alpha(mark, 181, 255)) && (118...137).contains(channel(mark, 181, 255, 1)) &&
            channel(mark, 181, 255, 0) < 8, "partly transparent color survives scaled drawing and PNG round trips"),
        ((407...417).contains(max(originalBox.width, originalBox.height)) && abs(originalBox.midX - 256) < 3 &&
            abs(originalBox.midY - 256) < 3 && alpha(bundled, 0, 0) == 0,
         "Cra's bundled Original icon normalizes onto the centered icon grid"),
        (NSGraphicsContext.current === outerContext && outerContext.imageInterpolation == .low,
         "the original normalization restores the previous graphics context and interpolation"),
    ]
}
