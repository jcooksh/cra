import AppKit
import CoreGraphics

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
        var passed: Bool { checks.count == 7 && checks.allSatisfy { $0.hasPrefix("PASS ") } }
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

        let image = NSImage(cgImage: source, size: NSSize(width: 6, height: 4))
        let backing = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        check(image.size == NSSize(width: 6, height: 4) && backing?.width == width && backing?.height == height &&
              NSImage(cgImage: source, size: .zero).size == NSSize(width: width, height: height),
              "a 2x NSImage retains its physical pixels while reporting its logical point size")
        let red = pixel(source, x: 2, y: 1), blue = pixel(source, x: 2, y: 6)
        let green = pixel(source, x: 8, y: 1)
        let clear = [0, 0, 0, 0]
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
}
