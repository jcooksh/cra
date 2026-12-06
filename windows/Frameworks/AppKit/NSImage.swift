import Foundation
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import CraDrawing
#endif

/// An image backed by decoded bitmap pixels, a drawing closure, or a supported system glyph.
public final class NSImage: NSCopying, Hashable {
    public enum ResizingMode: Int, Sendable {
        case tile = 0
        case stretch = 1
    }

    public static func == (lhs: NSImage, rhs: NSImage) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    public let sourceURL: URL?
    public let systemSymbolName: String?
    public var accessibilityDescription: String?
    public var isTemplate = false
    public var size: NSSize
    public var capInsets: NSEdgeInsets = NSEdgeInsetsZero
    public var resizingMode: ResizingMode = .stretch

    private init(copying source: NSImage) {
        sourceURL = source.sourceURL
        systemSymbolName = source.systemSymbolName
        accessibilityDescription = source.accessibilityDescription
        isTemplate = source.isTemplate
        size = source.size
        capInsets = source.capInsets
        resizingMode = source.resizingMode
        symbolStroke = source.symbolStroke
        symbolColors = source.symbolColors
        #if os(Windows)
        bitmap = source.bitmap
        addedRepresentations = source.addedRepresentations
        drawing = source.drawing
        drawingIsFlipped = source.drawingIsFlipped
        #endif
    }

    public func copy() -> Any { NSImage(copying: self) }
    public func copy(with zone: NSZone?) -> Any { copy() }

    #if os(Windows)
    private let bitmap: CGImage?
    private lazy var originalRepresentation: NSBitmapImageRep? = {
        guard let bitmap, bitmap.hasValidWindowsBitmap else { return nil }
        let rep = NSBitmapImageRep(cgImage: bitmap)
        rep.size = size
        return rep
    }()
    private var addedRepresentations: [NSBitmapImageRep] = []
    private var drawing: ((NSRect) -> Bool)?
    private var drawingIsFlipped = false

    public convenience init() {
        self.init(size: .zero)
    }

    public init(size: NSSize) {
        self.size = size
        bitmap = nil
        sourceURL = nil
        systemSymbolName = nil
        accessibilityDescription = nil
    }

    public init(size: NSSize, flipped: Bool, drawingHandler: @escaping (NSRect) -> Bool) {
        self.size = size
        self.drawing = drawingHandler
        drawingIsFlipped = flipped
        bitmap = nil
        sourceURL = nil
        systemSymbolName = nil
        accessibilityDescription = nil
    }

    public init(cgImage: CGImage, size: NSSize) {
        bitmap = cgImage
        self.size = size == .zero ? NSSize(width: cgImage.width, height: cgImage.height) : size
        sourceURL = nil
        systemSymbolName = nil
        accessibilityDescription = nil
    }

    /// Takes ownership of a buffer allocated by CraDrawing.
    @_spi(WindowsDrawing) public init?(bitmap: CraImagePixels, sourceURL: URL? = nil) {
        guard let pointer = bitmap.pixels else { return nil }
        let width = Int(bitmap.width), height = Int(bitmap.height)
        guard width > 0, height > 0, width <= 16_777_216 / height else {
            craFreeImageBuffer(pointer)
            return nil
        }
        self.sourceURL = sourceURL
        systemSymbolName = nil
        accessibilityDescription = nil
        size = NSSize(width: width, height: height)
        let pixels = Data(bytesNoCopy: pointer, count: width * height * 4,
                          deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
        self.bitmap = CGImage(width: width, height: height, alphaInfo: .premultipliedFirst, windowsBGRA: pixels)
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

    public var representations: [NSBitmapImageRep] {
        if let originalRepresentation { return [originalRepresentation] + addedRepresentations }
        return addedRepresentations
    }

    public func addRepresentation(_ representation: NSBitmapImageRep) {
        addedRepresentations.append(representation)
    }

    private func bitmapForDisplay(width: CGFloat, height: CGFloat) -> CGImage? {
        if addedRepresentations.isEmpty { return originalRepresentation?.cgImage }
        func covers(_ rep: NSBitmapImageRep) -> Bool {
            CGFloat(rep.pixelsWide) >= width && CGFloat(rep.pixelsHigh) >= height
        }
        let valid = representations.filter { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }
        let best = valid.min { a, b in
            let aCovers = covers(a), bCovers = covers(b)
            if aCovers != bCovers { return aCovers }
            let aPixels = a.pixelsWide * a.pixelsHigh
            let bPixels = b.pixelsWide * b.pixelsHigh
            return aCovers ? aPixels < bPixels : aPixels > bPixels
        }
        return best?.cgImage
    }

    @_spi(WindowsDrawing) public var windowsBitmap: CGImage? {
        if let bitmap = bitmapForDisplay(width: size.width, height: size.height) { return bitmap }
        return renderBitmap(size: size, scaleX: 1, scaleY: 1)
    }

    public var isValid: Bool { windowsBitmap?.hasValidWindowsBitmap == true }

    public func recommendedLayerContentsScale(_ preferredContentsScale: CGFloat) -> CGFloat {
        if preferredContentsScale.isFinite, preferredContentsScale > 0 {
            return preferredContentsScale
        }
        return 1
    }

    public func layerContents(forContentsScale scale: CGFloat) -> Any? {
        guard scale.isFinite, scale > 0 else { return nil }
        let transform = AffineTransform(scaleByX: scale, byY: scale)
        return cgImage(forProposedRect: nil, context: nil, hints: [.ctm: transform])
    }

    public var tiffRepresentation: Data? {
        guard let bitmap = windowsBitmap, bitmap.hasValidWindowsBitmap else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let encoded = bitmap.windowsBGRA.withUnsafeBytes {
            craEncodeImageTIFF($0.bindMemory(to: UInt8.self).baseAddress, UInt32(bitmap.width), UInt32(bitmap.height),
                               &bytes, &length)
        }
        guard encoded != 0, let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(length), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }

    public func cgImage(forProposedRect proposedRect: UnsafeMutablePointer<NSRect>?, context: NSGraphicsContext?,
                        hints: [NSImageHintKey: Any]?) -> CGImage? {
        let logicalSize = proposedRect?.pointee.size ?? size
        let scale: (CGFloat, CGFloat)
        if let transform = hints?[.ctm] as? AffineTransform {
            scale = (hypot(transform.m11, transform.m12), hypot(transform.m21, transform.m22))
        } else if let transform = context?.cgContext.ctm {
            scale = (hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        } else {
            scale = (1, 1)
        }
        if let bitmap = bitmapForDisplay(width: logicalSize.width * scale.0, height: logicalSize.height * scale.1) {
            return bitmap
        }
        return renderBitmap(size: logicalSize, scaleX: scale.0, scaleY: scale.1)
    }

    private func renderBitmap(size target: NSSize, scaleX: CGFloat, scaleY: CGFloat) -> CGImage? {
        let width = (target.width * scaleX).rounded(.up)
        let height = (target.height * scaleY).rounded(.up)
        guard size.width > 0, size.height > 0,
              (1...16_777_216).contains(width), (1...16_777_216).contains(height),
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                          CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let rendered = NSGraphicsContext.withCurrent(context, flipped: drawingIsFlipped) {
            let bounds = NSRect(origin: .zero, size: size)
            context.scaleBy(x: width / size.width, y: height / size.height)
            if let drawing {
                if drawingIsFlipped {
                    context.translateBy(x: 0, y: size.height)
                    context.scaleBy(x: 1, y: -1)
                }
                return drawing(bounds)
            }
            guard systemSymbolName != nil else { return false }
            draw(in: bounds, tint: nil)
            return true
        }
        return rendered ? context.makeImage() : nil
    }

    @_spi(WindowsDrawing) public func templateImage() -> NSImage? {
        guard let bitmap = windowsBitmap else { return nil }
        let image = NSImage(cgImage: bitmap, size: size)
        image.isTemplate = true
        return image
    }

    public func gaussianBlurredImage(width: UInt32, sigma: Float) -> NSImage? {
        guard let bitmap = windowsBitmap, bitmap.hasValidWindowsBitmap else { return nil }
        var output = CraImagePixels()
        let rendered = bitmap.windowsBGRA.withUnsafeBytes { bytes in
            craCreateBlurredImage(bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                                  UInt32(bitmap.width), UInt32(bitmap.height), width, sigma, &output)
        }
        guard rendered != 0 else { return nil }
        return NSImage(bitmap: output)
    }

    public func draw(in rect: NSRect) { draw(in: rect, tint: nil) }

    public func draw(in dstSpacePortionRect: NSRect, from srcSpacePortionRect: NSRect,
                     operation op: NSCompositingOperation, fraction requestedAlpha: CGFloat,
                     respectFlipped respectContextIsFlipped: Bool = false,
                     hints: [NSImageHintKey: Any]? = nil) {
        guard let graphics = NSGraphicsContext.current, !dstSpacePortionRect.isEmpty else { return }
        let cg = graphics.cgContext
        cg.saveGState()
        defer { cg.restoreGState() }
        if requestedAlpha < 1 { cg.setAlpha(max(0, min(1, requestedAlpha))) }
        if respectContextIsFlipped && graphics.isFlipped {
            cg.translateBy(x: 0, y: dstSpacePortionRect.minY + dstSpacePortionRect.maxY)
            cg.scaleBy(x: 1, y: -1)
        }
        draw(in: dstSpacePortionRect, tint: nil)
    }

    func draw(in rect: NSRect, tint: NSColor?) {
        guard let context = NSGraphicsContext.current?.cgContext, !rect.isEmpty else { return }
        if let image = drawing != nil ? renderBitmap(size: rect.size, scaleX: hypot(context.ctm.a, context.ctm.b),
                                                       scaleY: hypot(context.ctm.c, context.ctm.d)) : nil {
            drawBitmap(image.windowsBGRA, width: image.width, height: image.height, in: rect, context: context, tint: tint)
        } else if let bitmap = bitmapForDisplay(width: rect.width * hypot(context.ctm.a, context.ctm.b),
                                                height: rect.height * hypot(context.ctm.c, context.ctm.d)) {
            drawBitmap(bitmap.windowsBGRA, width: bitmap.width, height: bitmap.height, in: rect, context: context, tint: tint)
        } else if let systemSymbolName {
            let side = min(rect.width, rect.height)
            let arm = side * 0.29
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.midX + x, y: rect.midY + y) }
            let path = CGMutablePath()
            let ink = symbolInk(layer: 0, tint: tint)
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
                let color = ink.cgColor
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
                context.setFillColor(ink.cgColor)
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
                context.setFillColor(ink.cgColor)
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
            case "star.circle.fill":
                let disc = CGMutablePath()
                disc.addEllipse(in: rect.insetBy(dx: side * 0.07, dy: side * 0.07))
                context.saveGState()
                defer { context.restoreGState() }
                let hasMultipleColors: Bool
                if isTemplate && tint != nil { hasMultipleColors = false }
                else if case .palette(let colors) = symbolColors { hasMultipleColors = colors.count > 1 }
                else { hasMultipleColors = symbolColors != nil }
                if hasMultipleColors {
                    context.setFillColor(symbolInk(layer: 1, tint: tint).cgColor)
                    context.addPath(disc)
                    context.fillPath()
                } else {
                    path.addPath(disc)
                }
                for index in 0..<10 {
                    let angle = CGFloat.pi / 2 + CGFloat(index) * .pi / 5
                    let radius = side * (index.isMultiple(of: 2) ? 0.29 : 0.13)
                    let vertex = point(cos(angle) * radius, sin(angle) * radius)
                    if index == 0 { path.move(to: vertex) } else { path.addLine(to: vertex) }
                }
                path.closeSubpath()
                context.setFillColor(ink.cgColor)
                context.addPath(path)
                context.fillPath(using: hasMultipleColors ? .winding : .evenOdd)
                return
            case "circle.fill", "ellipsis":
                let radius = side * (systemSymbolName == "circle.fill" ? 0.39 : 0.075)
                let centers: [CGFloat] = systemSymbolName == "circle.fill" ? [0] : [-0.28, 0, 0.28]
                for center in centers {
                    path.addEllipse(in: NSRect(x: rect.midX + center * side - radius, y: rect.midY - radius,
                                               width: radius * 2, height: radius * 2))
                }
                context.saveGState()
                defer { context.restoreGState() }
                context.setFillColor(ink.cgColor)
                context.addPath(path)
                context.fillPath()
                return
            case "arrow.down":
                path.move(to: point(0, side * 0.37))
                path.addLine(to: point(0, -side * 0.35))
                path.move(to: point(-side * 0.24, -side * 0.08))
                path.addLine(to: point(0, -side * 0.35))
                path.addLine(to: point(side * 0.24, -side * 0.08))
            case "checkmark":
                path.move(to: point(-side * 0.34, -side * 0.015))
                path.addLine(to: point(-side * 0.10, -side * 0.25))
                path.addLine(to: point(side * 0.36, side * 0.27))
            case "textformat.alt":
                path.move(to: point(-side * 0.38, -side * 0.32))
                path.addLine(to: point(0, side * 0.33))
                path.addLine(to: point(side * 0.38, -side * 0.32))
                path.move(to: point(-side * 0.24, -side * 0.08))
                path.addLine(to: point(side * 0.24, -side * 0.08))
            case "star":
                for index in 0..<10 {
                    let angle = CGFloat.pi / 2 + CGFloat(index) * .pi / 5
                    let radius = side * (index.isMultiple(of: 2) ? 0.39 : 0.18)
                    let vertex = point(cos(angle) * radius, sin(angle) * radius)
                    if index == 0 { path.move(to: vertex) } else { path.addLine(to: vertex) }
                }
                path.closeSubpath()
            case "square.grid.2x2":
                for x: CGFloat in [-0.34, 0.08] {
                    for y: CGFloat in [-0.34, 0.08] {
                        let cell = CGRect(origin: point(side * x, side * y), size: CGSize(width: side * 0.26, height: side * 0.26))
                        path.addRoundedRect(in: cell, cornerWidth: side * 0.05, cornerHeight: side * 0.05)
                    }
                }
            case "sidebar.left", "sidebar.right":
                path.addRoundedRect(in: rect.insetBy(dx: side * 0.10, dy: side * 0.18),
                                    cornerWidth: side * 0.12, cornerHeight: side * 0.12)
                let x: CGFloat = systemSymbolName == "sidebar.left" ? -0.13 : 0.13
                path.move(to: point(x * side, -side * 0.27))
                path.addLine(to: point(x * side, side * 0.27))
            case "plus":
                path.move(to: point(-arm, 0))
                path.addLine(to: point(arm, 0))
                path.move(to: point(0, -arm))
                path.addLine(to: point(0, arm))
            case "puzzlepiece.extension":
                path.move(to: point(-arm, -arm))
                path.addLine(to: point(arm, -arm))
                path.addLine(to: point(arm, -side * 0.09))
                path.addQuadCurve(to: point(arm, side * 0.09), control: point(side * 0.03, 0))
                path.addLine(to: point(arm, arm))
                path.addLine(to: point(side * 0.09, arm))
                path.addQuadCurve(to: point(-side * 0.09, arm), control: point(0, side * 0.55))
                path.addLine(to: point(-arm, arm))
                path.closeSubpath()
            case "arrow.clockwise":
                path.move(to: point(side * 0.26, side * 0.23))
                path.addQuadCurve(to: point(-side * 0.32, side * 0.13), control: point(-side * 0.09, side * 0.56))
                path.addQuadCurve(to: point(-side * 0.13, -side * 0.32), control: point(-side * 0.46, -side * 0.16))
                path.addQuadCurve(to: point(side * 0.32, -side * 0.11), control: point(side * 0.20, -side * 0.43))
                path.move(to: point(side * 0.28, side * 0.41))
                path.addLine(to: point(side * 0.28, side * 0.17))
                path.addLine(to: point(side * 0.04, side * 0.17))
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
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(side * symbolStroke)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(path)
            context.strokePath()
        }
    }
    private func drawBitmap(_ source: Data, width: Int, height: Int, in rect: NSRect, context: CGContext, tint: NSColor?) {
        var pixels = source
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
        context.drawWindowsBGRA(pixels, width: width, height: height, in: rect)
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

    fileprivate enum SymbolColors {
        case palette([NSColor])
        case hierarchy(NSColor)
    }

    public struct SymbolConfiguration {
        fileprivate var pointSize: CGFloat?
        fileprivate var weight: NSFont.Weight?
        fileprivate var colors: SymbolColors?

        public init(pointSize: CGFloat, weight: NSFont.Weight) {
            self.pointSize = pointSize
            self.weight = weight
        }

        public init(paletteColors: [NSColor]) { colors = .palette(paletteColors) }
        public init(hierarchicalColor: NSColor) { colors = .hierarchy(hierarchicalColor) }

        public func applying(_ configuration: SymbolConfiguration) -> SymbolConfiguration {
            var merged = self
            merged.pointSize = configuration.pointSize ?? pointSize
            merged.weight = configuration.weight ?? weight
            merged.colors = configuration.colors ?? colors
            return merged
        }
    }

    private var symbolStroke: CGFloat = 0.13
    private var symbolColors: SymbolColors?

    private func symbolInk(layer: Int, tint: NSColor?) -> NSColor {
        if isTemplate, let tint { return tint }
        switch symbolColors {
        case .palette(let colors): return colors.isEmpty ? tint ?? .labelColor : colors[min(layer, colors.count - 1)]
        case .hierarchy(let color): return layer == 0 ? color : color.withAlphaComponent(color.alpha * 0.6)
        case nil: return tint ?? .labelColor
        }
    }

    public func withSymbolConfiguration(_ configuration: SymbolConfiguration) -> NSImage? {
        let pointSize = configuration.pointSize ?? size.width
        guard let systemSymbolName, pointSize.isFinite && pointSize > 0 else { return nil }
        var stroke = symbolStroke
        if let weight = configuration.weight?.rawValue {
            stroke = weight < 400 ? 0.10 : weight >= 600 ? 0.17 : 0.13
        }
        let image = NSImage(symbolName: systemSymbolName, description: accessibilityDescription, size: pointSize, stroke: stroke)
        image.symbolColors = configuration.colors ?? symbolColors
        image.isTemplate = isTemplate
        return image
    }

    public convenience init?(systemSymbolName: String, accessibilityDescription: String?) {
        guard ["xmark", "chevron.up", "chevron.down", "magnifyingglass", "arrow.right", "globe", "info.circle",
               "link", "arrow.turn.down.right", "minus.circle.fill", "lock.fill", "arrow.left", "arrow.turn.down.left",
               "arrow.up.left.and.arrow.down.right", "envelope", "envelope.fill", "cursorarrow", "pin.fill",
               "folder", "computermouse.fill", "calendar", "phone", "message", "star.circle.fill", "circle.fill",
               "ellipsis", "arrow.down", "checkmark", "sidebar.left", "sidebar.right", "arrow.clockwise",
               "plus", "puzzlepiece.extension", "star", "square.grid.2x2", "textformat.alt"].contains(systemSymbolName) else { return nil }
        self.init(symbolName: systemSymbolName, description: accessibilityDescription, size: 12, stroke: 0.13)
    }

    private init(symbolName: String, description: String?, size: CGFloat, stroke: CGFloat) {
        sourceURL = nil
        systemSymbolName = symbolName
        accessibilityDescription = description
        self.size = NSSize(width: size, height: size)
        symbolStroke = stroke
        #if os(Windows)
        bitmap = nil
        #endif
    }
}

#if os(Windows)
public enum NSImageHintKey: Hashable { case ctm }

extension NSImage: NSPasteboardWriting {
    private static func firstImage(on pasteboard: NSPasteboard) -> NSImage? {
        pasteboard.pasteboardItems?.lazy.compactMap(\.image).first
    }

    public static func canInit(with pasteboard: NSPasteboard) -> Bool { firstImage(on: pasteboard) != nil }

    public convenience init?(pasteboard: NSPasteboard) {
        guard let source = Self.firstImage(on: pasteboard),
              let bitmap = source.windowsBitmap else { return nil }
        self.init(cgImage: bitmap, size: source.size)
    }

    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        bitmapForDisplay(width: size.width, height: size.height) != nil ? [.png, .windowsDIB] : []
    }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard let bitmap = bitmapForDisplay(width: size.width, height: size.height) else { return nil }
        if type == .windowsDIB {
            return WindowsClipboardBitmap.makeDIB(fromBGRA: bitmap.windowsBGRA, width: bitmap.width, height: bitmap.height)
        }
        guard type == .png else { return nil }
        var bytes: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let encoded = bitmap.windowsBGRA.withUnsafeBytes {
            craEncodeImageBGRA($0.bindMemory(to: UInt8.self).baseAddress, UInt32(bitmap.width), UInt32(bitmap.height),
                               0, 0, &bytes, &length)
        }
        guard encoded != 0, let bytes else { return nil }
        return Data(bytesNoCopy: bytes, count: Int(length), deallocator: .custom { buffer, _ in craFreeImageBuffer(buffer) })
    }
}
#endif
