import AppKit
import CoreGraphics
import Foundation
import ImageIO

@MainActor
enum ImageRoundTripChecks {
    static let width = 12
    static let height = 8
    static let bounds = CGRect(x: 0, y: 0, width: width, height: height)

    static func raster() -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func pixel(_ image: CGImage?, x: Int, y: Int) -> [Int] {
        guard let image, let context = raster() else { return [] }
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let start = y * context.bytesPerRow + 4 * x
        return (start..<(start + 4)).map { Int(bytes[$0]) }
    }

    static func isNear(_ actual: [Int], _ expected: [Int]) -> Bool {
        actual.count == expected.count && zip(actual, expected).allSatisfy { pair in abs(pair.0 - pair.1) <= 2 }
    }

    struct Result {
        var checks: [String]
        var displayed: NSImage?
        var passed: Bool { checks.count == 14 && checks.allSatisfy { $0.hasPrefix("PASS ") } }
    }

    static func exercise() -> Result {
        var result = Result(checks: [], displayed: nil)
        func check(_ value: Bool, _ name: String) {
            result.checks.append((value ? "PASS " : "FAIL ") + name)
        }

        guard let context = raster() else { return result }
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 4, width: 6, height: 4))
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 6, y: 4, width: 6, height: 4))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 6, height: 4))
        guard let source = context.makeImage() else { return result }
        check(checkExtensionIcon(source), "the original extension icon loader selects its 1x and 2x bitmap representations")

        let image = NSImage(cgImage: source, size: NSSize(width: 6, height: 4))
        let backing = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        check(image.size == NSSize(width: 6, height: 4) && backing?.width == width && backing?.height == height &&
              NSImage(cgImage: source, size: .zero).size == NSSize(width: width, height: height),
              "a 2x NSImage retains its physical pixels while reporting its logical point size")
        let red = pixel(source, x: 2, y: 1), blue = pixel(source, x: 2, y: 6)
        let green = pixel(source, x: 8, y: 1)
        let clear = [0, 0, 0, 0]
        let tiff = image.tiffRepresentation
        let decodedTIFF = tiff.flatMap(NSBitmapImageRep.init(data:))?.cgImage
        let signature = tiff.map { Array($0.prefix(4)) }
        check((signature == [73, 73, 42, 0] || signature == [77, 77, 0, 42]) &&
              decodedTIFF?.width == width && decodedTIFF?.height == height &&
              isNear(pixel(decodedTIFF, x: 2, y: 1), red) && isNear(pixel(decodedTIFF, x: 2, y: 6), blue) &&
              isNear(pixel(decodedTIFF, x: 8, y: 1), green) && isNear(pixel(decodedTIFF, x: 8, y: 6), clear),
              "TIFF export preserves source pixels, channel order and transparency through NSBitmapImageRep")
        let sourceHasDistinctSamples = red.first == 255 && red.last == 255 && blue.count == 4 &&
            blue[2] == 255 && blue[0] < 16 && green.count == 4 && (123...129).contains(green[1]) && (124...129).contains(green[3])
        check(sourceHasDistinctSamples && isNear(pixel(backing, x: 2, y: 1), red) &&
              isNear(pixel(backing, x: 2, y: 6), blue) && isNear(pixel(backing, x: 8, y: 1), green) &&
              isNear(pixel(backing, x: 8, y: 6), clear),
              "the CGImage to NSImage round trip preserves asymmetric rows and premultiplied alpha (source samples \(red), \(blue), \(green) and clear \(pixel(backing, x: 8, y: 6)))")

        let imageRep = NSBitmapImageRep(cgImage: source)
        imageRep.size = NSSize(width: 6, height: 4)
        check(imageRep.pixelsWide == width && imageRep.pixelsHigh == height && imageRep.size == image.size &&
              isNear(pixel(imageRep.cgImage, x: 8, y: 1), green),
              "bitmap representation point size is independent of pixel dimensions and image samples")

        let png = imageRep.representation(using: .png, properties: [:])
        let decoded = png.flatMap { NSImage(data: $0) }?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        check(decoded?.width == width && decoded?.height == height && isNear(pixel(decoded, x: 8, y: 1), green) &&
              isNear(pixel(decoded, x: 2, y: 6), blue),
              "the original favicon and snapshot PNG encoding pattern preserves alpha and row order")

        let board = NSPasteboard(name: .init("Cra image validation \(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.setData(Data([1, 2, 3]), forType: .png)
        let rejectsInvalid = !NSImage.canInit(with: board) && NSImage(pasteboard: board) == nil
        if let png { board.setData(png, forType: .png) }
        check(rejectsInvalid && NSImage.canInit(with: board) && NSImage(pasteboard: board)?.isValid == true &&
              !NSImage(size: image.size).isValid,
              "Easel's paste validation distinguishes a decodable image from empty or corrupt data")

        let drawn = NSImage(size: image.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(rect)
            return true
        }
        let layerRaster = drawn.layerContents(forContentsScale: 2) as? CGImage
        check(layerRaster?.width == width && layerRaster?.height == height &&
              isNear(pixel(layerRaster, x: 2, y: 1), red) && drawn.layerContents(forContentsScale: .nan) == nil,
              "layer image content rasterizes original drawings at the requested display scale")

        let pngSource = png.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
        let decodedFrame = pngSource.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        let crop = decodedFrame?.cropping(to: CGRect(x: -1.25, y: 0.5, width: 3.75, height: 1.75))
        let low = decodedFrame?.cropping(to: CGRect(x: 1, y: 5, width: 3, height: 2))
        check(crop?.width == 3 && crop?.height == 3 && isNear(pixel(crop, x: 5, y: 3), red) &&
              isNear(pixel(low, x: 5, y: 3), blue) &&
              decodedFrame?.cropping(to: CGRect(x: 99, y: 99, width: 4, height: 4)) == nil,
              "Page screenshots crop integral top-down pixels and clip to the image edge")

        // Two 3x2 GIF frames, red then blue. Exercise indexed metadata and decoding independently.
        let gif = Data(base64Encoded: "R0lGODlhAwACAIEAAP8AAAAAAAAAAAAAACH5BAAFAAAALAAAAAADAAIAAAgGAAEIHBgQACH5BAEFAAEALAAAAAADAAIAgQAA/wAAAAAAAAAAAAgGAAEIHBgQADs=")!
        let frames = CGImageSourceCreateWithData(gif as CFData, nil)
        let metadata = frames.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 1, nil) } as? [CFString: Any]
        let second = frames.flatMap { CGImageSourceCreateImageAtIndex($0, 1, nil) }
        check(frames.map(CGImageSourceGetCount) == 2 && metadata?[kCGImagePropertyPixelWidth] as? Int == 3 &&
              metadata?[kCGImagePropertyPixelHeight] as? Int == 2 && isNear(pixel(second, x: 4, y: 4), [0, 0, 255, 255]),
              "The same encoded data exposes frame count, per-frame dimensions, and the requested frame (\(pixel(second, x: 4, y: 4)))")
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2]
        let thumbnail = frames.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
        let invalid = CGImageSourceCreateWithData(Data([1, 2, 3]) as CFData, nil)
        check(thumbnail?.width == 2 && thumbnail?.height == 1 && isNear(pixel(thumbnail, x: 4, y: 4), [255, 0, 0, 255]) &&
              frames.flatMap({ CGImageSourceCreateImageAtIndex($0, 2, nil) }) == nil &&
              invalid.map(CGImageSourceGetCount) == 0 && invalid.flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) == nil,
              "Bounded in-memory thumbnail preserves the selected frame and rejects invalid input (\(thumbnail?.width ?? 0)x\(thumbnail?.height ?? 0), \(pixel(thumbnail, x: 4, y: 4)))")

        let before = imageRep.cgImage
        if let editor = NSGraphicsContext(bitmapImageRep: imageRep)?.cgContext {
            editor.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            editor.fill(CGRect(x: 0, y: 2, width: 3, height: 2))
        }
        let newContext = NSGraphicsContext(bitmapImageRep: imageRep)?.cgContext
        check(newContext?.ctm.a == 2 && abs(newContext?.ctm.d ?? 0) == 2 &&
              isNear(pixel(before, x: 2, y: 1), red) &&
              isNear(pixel(imageRep.cgImage, x: 2, y: 1), [255, 255, 255, 255]) &&
              isNear(pixel(source, x: 2, y: 1), red),
              "drawing into a CGImage-backed representation updates subsequent snapshots without changing the source")

        guard let padded = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: width * 4 + 16, bitsPerPixel: 32),
              let overlay = NSGraphicsContext(bitmapImageRep: padded)?.cgContext else { return result }
        overlay.setFillColor(CGColor(red: 1, green: 1, blue: 0, alpha: 0.5))
        overlay.fill(CGRect(x: 2, y: 1, width: 3, height: 2))
        let paint = pixel(padded.cgImage, x: 3, y: 6)
        check(padded.bytesPerRow > width * 4 && isNear(paint, [128, 128, 0, 128]) &&
              isNear(pixel(padded.cgImage, x: 3, y: 1), clear),
              "bitmap snapshots respect padded row stride and preserve transparent regions")
        let flattened = padded.cgImage.flatMap { CaptureImageComposition.flatten(source, overlay: $0) }
        let expectedComposite = paint.count == 4 && blue.count == 4
            ? (0..<3).map { paint[$0] + blue[$0] * (255 - paint[3]) / 255 } + [255] : []
        check(flattened?.width == width && flattened?.height == height &&
              isNear(pixel(flattened, x: 3, y: 6), expectedComposite) &&
              isNear(pixel(flattened, x: 2, y: 1), red) &&
              isNear(pixel(flattened, x: 8, y: 6), clear),
              "the original Capture Editor composites at capture resolution (paint \(paint), expected \(expectedComposite), actual \(pixel(flattened, x: 3, y: 6)), clear \(pixel(flattened, x: 8, y: 6)))")
        result.displayed = flattened.map { NSImage(cgImage: $0, size: NSSize(width: 6, height: 4)) }
        return result
    }

    private static func checkExtensionIcon(_ low: CGImage) -> Bool {
        guard let context = CGContext(data: nil, width: width * 2, height: height * 2, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(low, in: CGRect(x: 0, y: 0, width: width * 2, height: height * 2))
        guard let high = context.makeImage(),
              let one = NSBitmapImageRep(cgImage: low).representation(using: .png, properties: [:]),
              let two = NSBitmapImageRep(cgImage: high).representation(using: .png, properties: [:]) else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            try one.write(to: folder.appendingPathComponent("one.png"))
            try two.write(to: folder.appendingPathComponent("two.png"))
            guard let icon = ExtensionImporter.icon(["12": "one.png", "24": "two.png"], folder: folder, points: 12) else {
                return false
            }
            let retina = AffineTransform(scaleByX: 2, byY: 2)
            return icon.representations.map(\.pixelsWide) == [12, 24] &&
                icon.representations.allSatisfy { $0.size == NSSize(width: 12, height: 8) } &&
                icon.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width == 12 &&
                icon.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: retina])?.width == 24 &&
                (icon.layerContents(forContentsScale: 1) as? CGImage)?.width == 12 &&
                (icon.layerContents(forContentsScale: 2) as? CGImage)?.width == 24
        } catch {
            return false
        }
    }
}
