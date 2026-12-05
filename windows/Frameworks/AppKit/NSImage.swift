import Foundation
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
#endif

/// An image backed by decoded bitmap pixels or a supported system glyph.
public final class NSImage {
    public let sourceURL: URL?
    public let systemSymbolName: String?
    public var accessibilityDescription: String?
    public var isTemplate = false
    public let size: NSSize

    #if os(Windows)
    private let pixels: Data?

    private init(pixels: Data, size: NSSize) {
        self.pixels = pixels
        self.size = size
        sourceURL = nil
        systemSymbolName = nil
        accessibilityDescription = nil
    }

    /// Takes ownership of a buffer allocated by CraDrawing.
    @_spi(WindowsDrawing) public init?(bitmap: CraImagePixels, sourceURL: URL? = nil) {
        guard let pointer = bitmap.pixels else { return nil }
        self.sourceURL = sourceURL
        systemSymbolName = nil
        accessibilityDescription = nil
        size = NSSize(width: Int(bitmap.width), height: Int(bitmap.height))
        pixels = Data(bytesNoCopy: pointer, count: Int(bitmap.width) * Int(bitmap.height) * 4,
                      deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }

    public convenience init?(contentsOfFile path: String) {
        guard !path.isEmpty else { return nil }
        self.init(contentsOf: URL(fileURLWithPath: path))
    }

    public convenience init?(contentsOf url: URL) {
        guard url.isFileURL, !url.path.utf16.contains(0) else { return nil }
        var bitmap = CraImagePixels()
        guard craDecodeImageFile(Array(url.path.utf16) + [0], &bitmap) != 0 else { return nil }
        self.init(bitmap: bitmap, sourceURL: url)
    }

    public convenience init?(data: Data) {
        guard let count = UInt32(exactly: data.count) else { return nil }
        var bitmap = CraImagePixels()
        let decoded = data.withUnsafeBytes { bytes in
            craDecodeImageData(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), count, &bitmap)
        }
        guard decoded != 0 else { return nil }
        self.init(bitmap: bitmap)
    }

    @_spi(WindowsDrawing) public var windowsBitmap: CGImage? {
        guard let pixels else { return nil }
        return CGImage(width: Int(size.width), height: Int(size.height), alphaInfo: .premultipliedFirst,
                       windowsBGRA: pixels)
    }

    @_spi(WindowsDrawing) public func templateImage() -> NSImage? {
        guard let pixels else { return nil }
        let image = NSImage(pixels: pixels, size: size)
        image.isTemplate = true
        return image
    }

    public func gaussianBlurredImage(width: UInt32, sigma: Float) -> NSImage? {
        guard let pixels else { return nil }
        var bitmap = CraImagePixels()
        let rendered = pixels.withUnsafeBytes { bytes in
            craCreateBlurredImage(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                                  UInt32(size.width), UInt32(size.height), width, sigma, &bitmap)
        }
        guard rendered != 0 else { return nil }
        return NSImage(bitmap: bitmap)
    }

    public func draw(in rect: NSRect) { draw(in: rect, tint: nil) }

    func draw(in rect: NSRect, tint: NSColor?) {
        guard let context = NSGraphicsContext.current?.cgContext, !rect.isEmpty else { return }
        if var pixels {
            if isTemplate, let color = tint {
                let count = pixels.count
                pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    for index in stride(from: 0, to: count, by: 4) {
                        let alpha = CGFloat(buffer[index + 3]) * color.alpha
                        buffer[index] = UInt8((color.blue * alpha).rounded())
                        buffer[index + 1] = UInt8((color.green * alpha).rounded())
                        buffer[index + 2] = UInt8((color.red * alpha).rounded())
                        buffer[index + 3] = UInt8(alpha.rounded())
                    }
                }
            }
            context.drawWindowsBGRA(pixels, width: Int(size.width), height: Int(size.height), in: rect)
        } else if let systemSymbolName {
            let side = min(rect.width, rect.height)
            let arm = side * 0.29
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.midX + x, y: rect.midY + y) }
            let path = CGMutablePath()
            switch systemSymbolName {
            case "xmark":
                path.move(to: point(-arm, -arm))
                path.addLine(to: point(arm, arm))
                path.move(to: point(arm, -arm))
                path.addLine(to: point(-arm, arm))
            case "chevron.up", "chevron.down":
                let direction: CGFloat = systemSymbolName == "chevron.up" ? 1 : -1
                path.move(to: point(-arm, -arm * direction / 2))
                path.addLine(to: point(0, arm * direction / 2))
                path.addLine(to: point(arm, -arm * direction / 2))
            case "arrow.right", "arrow.left":
                let direction: CGFloat = systemSymbolName == "arrow.left" ? -1 : 1
                path.move(to: point(-side * 0.35 * direction, 0))
                path.addLine(to: point(side * 0.36 * direction, 0))
                path.move(to: point(side * 0.10 * direction, side * 0.25))
                path.addLine(to: point(side * 0.36 * direction, 0))
                path.addLine(to: point(side * 0.10 * direction, -side * 0.25))
            case "info.circle":
                path.addEllipse(in: rect.insetBy(dx: side * 0.12, dy: side * 0.12))
                path.move(to: point(0, -side * 0.15))
                path.addLine(to: point(0, side * 0.025))
                path.move(to: point(0, side * 0.16))
                path.addLine(to: point(0, side * 0.17))
            case "arrow.turn.down.right", "arrow.turn.down.left":
                let direction: CGFloat = systemSymbolName == "arrow.turn.down.left" ? -1 : 1
                path.move(to: point(-arm * direction, arm))
                path.addLine(to: point(-arm * direction, -arm / 2))
                path.addLine(to: point(arm * direction, -arm / 2))
                path.move(to: point(arm / 3 * direction, arm / 6))
                path.addLine(to: point(arm * direction, -arm / 2))
                path.addLine(to: point(arm / 3 * direction, -arm))
            case "lock.fill":
                path.move(to: point(-arm * 0.58, 0))
                path.addLine(to: point(-arm * 0.58, arm * 0.55))
                path.addQuadCurve(to: point(0, arm * 1.2), control: point(-arm * 0.58, arm * 1.2))
                path.addQuadCurve(to: point(arm * 0.58, arm * 0.55), control: point(arm * 0.58, arm * 1.2))
                path.addLine(to: point(arm * 0.58, 0))
                let color = (tint ?? .labelColor).cgColor
                context.saveGState()
                defer { context.restoreGState() }
                context.setStrokeColor(color)
                context.setLineWidth(side * symbolStroke)
                context.addPath(path)
                context.strokePath()
                let body = NSRect(x: rect.midX - arm, y: rect.midY - arm, width: arm * 2, height: arm * 1.25)
                let lock = CGPath(roundedRect: body, cornerWidth: arm * 0.22, cornerHeight: arm * 0.22, transform: nil)
                context.setFillColor(color)
                context.addPath(lock)
                context.fillPath()
                return
            case "minus.circle.fill":
                path.addEllipse(in: NSRect(x: rect.midX - side * 0.43, y: rect.midY - side * 0.43,
                                           width: side * 0.86, height: side * 0.86))
                path.addRect(NSRect(x: rect.midX - arm, y: rect.midY - side * 0.055,
                                    width: arm * 2, height: side * 0.11))
                context.saveGState()
                defer { context.restoreGState() }
                context.setFillColor((tint ?? .labelColor).cgColor)
                context.addPath(path)
                context.fillPath(using: .evenOdd)
                return
            case "link":
                path.move(to: point(-arm * 0.2, -arm * 0.9))
                path.addLine(to: point(-arm * 0.75, -arm * 1.4))
                path.addQuadCurve(to: point(-arm * 1.4, -arm * 0.75), control: point(-arm * 1.6, -arm * 1.6))
                path.addLine(to: point(-arm * 0.25, arm * 0.4))
                path.addQuadCurve(to: point(arm * 0.4, arm * 0.25), control: point(arm * 0.15, arm * 0.8))
                path.move(to: point(arm * 0.2, arm * 0.9))
                path.addLine(to: point(arm * 0.75, arm * 1.4))
                path.addQuadCurve(to: point(arm * 1.4, arm * 0.75), control: point(arm * 1.6, arm * 1.6))
                path.addLine(to: point(arm * 0.25, -arm * 0.4))
                path.addQuadCurve(to: point(-arm * 0.4, -arm * 0.25), control: point(-arm * 0.15, -arm * 0.8))
            case "globe":
                path.addEllipse(in: rect.insetBy(dx: side * 0.12, dy: side * 0.12))
                path.addEllipse(in: rect.insetBy(dx: side * 0.3, dy: side * 0.12))
                path.move(to: point(-side * 0.38, 0))
                path.addLine(to: point(side * 0.38, 0))
            case "envelope", "envelope.fill":
                let envelope = CGRect(x: rect.midX - side * 0.36, y: rect.midY - side * 0.26,
                                      width: side * 0.72, height: side * 0.52)
                path.addRoundedRect(in: envelope, cornerWidth: side * 0.04, cornerHeight: side * 0.04)
                path.move(to: point(-side * 0.31, side * 0.19))
                path.addLine(to: point(0, -side * 0.05))
                path.addLine(to: point(side * 0.31, side * 0.19))
            case "cursorarrow":
                path.move(to: point(-arm, arm))
                path.addLine(to: point(arm, -arm * 0.25))
                path.addLine(to: point(arm * 0.20, -arm * 0.32))
                path.addLine(to: point(arm * 0.42, -arm))
                path.addLine(to: point(0, -arm * 1.12))
                path.addLine(to: point(-arm * 0.23, -arm * 0.45))
                path.addLine(to: point(-arm, -arm * 0.95))
                path.closeSubpath()
                context.saveGState()
                defer { context.restoreGState() }
                context.setFillColor((tint ?? .labelColor).cgColor)
                context.addPath(path)
                context.fillPath()
                return
            case "arrow.up.left.and.arrow.down.right":
                for d: CGFloat in [-1, 1] {
                    path.move(to: point(0.12 * arm * d, -0.12 * arm * d))
                    path.addLine(to: point(arm * d, -arm * d))
                    path.move(to: point(0.45 * arm * d, -arm * d))
                    path.addLine(to: point(arm * d, -arm * d))
                    path.addLine(to: point(arm * d, -0.45 * arm * d))
                }
            case "pin.fill":
                path.addEllipse(in: CGRect(x: rect.midX - arm * 0.75, y: rect.midY,
                                           width: arm * 1.5, height: arm * 1.2))
                path.move(to: point(0, 0))
                path.addLine(to: point(0, -arm * 1.3))
            case "folder":
                path.move(to: point(-arm * 1.1, -arm * 0.8))
                path.addLine(to: point(-arm * 1.1, arm * 0.8))
                path.addLine(to: point(-arm * 0.25, arm * 0.8))
                path.addLine(to: point(0, arm * 0.43))
                path.addLine(to: point(arm * 1.1, arm * 0.43))
                path.addLine(to: point(arm * 1.1, -arm * 0.8))
                path.closeSubpath()
            case "computermouse.fill":
                let body = CGRect(x: rect.midX - arm * 0.72, y: rect.midY - arm * 1.15,
                                  width: arm * 1.44, height: arm * 2.3)
                path.addRoundedRect(in: body, cornerWidth: arm * 0.55, cornerHeight: arm * 0.55)
                path.move(to: point(0, arm))
                path.addLine(to: point(0, arm * 0.28))
            case "calendar":
                path.addRoundedRect(in: CGRect(x: rect.midX - arm, y: rect.midY - arm,
                                                width: arm * 2, height: arm * 2),
                                    cornerWidth: arm * 0.18, cornerHeight: arm * 0.18)
                path.move(to: point(-arm, arm * 0.42))
                path.addLine(to: point(arm, arm * 0.42))
            case "phone":
                path.move(to: point(-arm, arm))
                path.addQuadCurve(to: point(arm, -arm), control: point(-arm, -arm))
            case "message":
                path.addRoundedRect(in: CGRect(x: rect.midX - arm, y: rect.midY - arm * 0.55,
                                                width: arm * 2, height: arm * 1.6),
                                    cornerWidth: arm * 0.25, cornerHeight: arm * 0.25)
                path.move(to: point(-arm * 0.55, -arm * 0.55))
                path.addLine(to: point(-arm * 0.72, -arm))
                path.addLine(to: point(0, -arm * 0.55))
            case "magnifyingglass":
                let circle = NSRect(x: rect.midX - side * 0.37, y: rect.midY - side * 0.18,
                                    width: side * 0.55, height: side * 0.55)
                path.addEllipse(in: circle)
                path.move(to: point(side * 0.12, -side * 0.13))
                path.addLine(to: point(side * 0.36, -side * 0.37))
            default:
                return
            }
            context.saveGState()
            defer { context.restoreGState() }
            context.setStrokeColor((tint ?? .labelColor).cgColor)
            context.setLineWidth(side * symbolStroke)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(path)
            context.strokePath()
        }
    }
    #else
    public init?(contentsOf url: URL) {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        sourceURL = url
        systemSymbolName = nil
        accessibilityDescription = nil
        size = .zero
    }
    #endif

    public struct SymbolConfiguration {
        let pointSize: CGFloat
        let weight: NSFont.Weight

        public init(pointSize: CGFloat, weight: NSFont.Weight) {
            self.pointSize = pointSize
            self.weight = weight
        }
    }

    private var symbolStroke: CGFloat = 0.13

    public func withSymbolConfiguration(_ configuration: SymbolConfiguration) -> NSImage? {
        guard let systemSymbolName, configuration.pointSize.isFinite && configuration.pointSize > 0 else { return nil }
        let weight = configuration.weight.rawValue
        let stroke: CGFloat = weight < 400 ? 0.10 : weight >= 600 ? 0.17 : 0.13
        return NSImage(symbolName: systemSymbolName, description: accessibilityDescription,
                       size: configuration.pointSize, stroke: stroke)
    }

    public convenience init?(systemSymbolName: String, accessibilityDescription: String?) {
        guard ["xmark", "chevron.up", "chevron.down", "magnifyingglass", "arrow.right", "globe", "info.circle",
               "link", "arrow.turn.down.right", "minus.circle.fill", "lock.fill", "arrow.left", "arrow.turn.down.left",
               "arrow.up.left.and.arrow.down.right", "envelope", "envelope.fill", "cursorarrow", "pin.fill",
               "folder", "computermouse.fill", "calendar", "phone", "message"].contains(systemSymbolName) else { return nil }
        self.init(symbolName: systemSymbolName, description: accessibilityDescription, size: 12, stroke: 0.13)
    }

    private init(symbolName: String, description: String?, size: CGFloat, stroke: CGFloat) {
        sourceURL = nil
        systemSymbolName = symbolName
        accessibilityDescription = description
        self.size = NSSize(width: size, height: size)
        symbolStroke = stroke
        #if os(Windows)
        pixels = nil
        #endif
    }
}

#if os(Windows)
extension NSImage: NSPasteboardWriting {
    public convenience init?(pasteboard: NSPasteboard) {
        guard let source = pasteboard.pasteboardItems?.lazy.compactMap(\.image).first,
              let pixels = source.pixels else { return nil }
        self.init(pixels: pixels, size: source.size)
    }

    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        pixels == nil ? [] : [.png, .windowsDIB]
    }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard let pixels else { return nil }
        if type == .windowsDIB {
            return WindowsClipboardBitmap.makeDIB(fromBGRA: pixels, width: Int(size.width), height: Int(size.height))
        }
        guard type == .png else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let encoded = pixels.withUnsafeBytes {
            craEncodeImageBGRA($0.bindMemory(to: UInt8.self).baseAddress, UInt32(size.width), UInt32(size.height),
                               0, 0, &bytes, &length)
        }
        guard encoded != 0, let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(length), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }
}
#endif
