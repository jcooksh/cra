@_exported import CoreGraphics
@_spi(WindowsDrawing) import CoreGraphics
import Foundation
#if os(Windows)
import WinSDK
#endif

public typealias NSImageInterpolation = CGInterpolationQuality

/// The graphics context scoped to the current thread's drawing operation.
public final class NSGraphicsContext {
    private static let currentKey = "Cra.AppKit.graphicsContext"
    private static let savedKey = "Cra.AppKit.savedGraphicsContexts"

    private final class SavedContexts { var contexts: [NSGraphicsContext?] = [] }

    public static var current: NSGraphicsContext? {
        get { Thread.current.threadDictionary[currentKey] as? NSGraphicsContext }
        set {
            let storage = Thread.current.threadDictionary
            if let newValue { storage[currentKey] = newValue }
            else { storage.removeObject(forKey: currentKey) }
        }
    }

    public static func saveGraphicsState() {
        let storage = Thread.current.threadDictionary
        let saved = storage[savedKey] as? SavedContexts ?? SavedContexts()
        let context = current
        context?.cgContext.saveGState()
        saved.contexts.append(context)
        storage[savedKey] = saved
    }

    public static func restoreGraphicsState() {
        let storage = Thread.current.threadDictionary
        guard let saved = storage[savedKey] as? SavedContexts, !saved.contexts.isEmpty else { return }
        let context = saved.contexts.removeLast()
        if saved.contexts.isEmpty { storage.removeObject(forKey: savedKey) }
        current = context
        context?.cgContext.restoreGState()
    }

    public let cgContext: CGContext

    public var imageInterpolation: NSImageInterpolation {
        get { cgContext.interpolationQuality }
        set { cgContext.interpolationQuality = newValue }
    }

    private init(_ context: CGContext) { cgContext = context }

    private static func withCurrent(_ context: CGContext, _ draw: () -> Void) {
        let previous = current
        current = NSGraphicsContext(context)
        defer { current = previous }
        draw()
    }

    #if os(Windows)
    public convenience init?(bitmapImageRep: NSBitmapImageRep) { self.init(bitmapImageRep.context) }

    static func paint(_ view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect, opacity: CGFloat,
                      windowHeight: CGFloat, scale: CGFloat) {
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        let deviceClip = deviceClip(clip, windowHeight: windowHeight, scale: scale)
        guard let geometry = view.backingGeometry() else { return }
        let dirty = clip.applying(geometry.transform.inverted())
        WindowsCoreGraphics.draw(in: dc, clip: deviceClip, transform: transform) { ctx in
            MainActor.assumeIsolated {
                withCurrent(ctx) {
                    if let layer = view.layer, !layer.isHidden {
                        paintGradient(layer, in: view.bounds, flipped: view.isFlipped, opacity: opacity, context: ctx)
                        paintBitmap(layer, in: view.bounds, flipped: view.isFlipped, opacity: opacity, context: ctx)
                    }
                    if opacity < 1 {
                        ctx.setAlpha(opacity)
                        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                        view.draw(dirty)
                        ctx.endTransparencyLayer()
                    } else {
                        view.draw(dirty)
                    }
                }
            }
        }
    }
    static func paintBacking(_ view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect, opacity: CGFloat,
                             windowHeight: CGFloat, scale: CGFloat) {
        guard let layer = view.layer, !layer.isHidden,
              let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        WindowsCoreGraphics.draw(in: dc, clip: deviceClip(clip, windowHeight: windowHeight, scale: scale), transform: transform) { context in
            context.setAlpha(opacity)
            if let color = layer.backgroundColor {
                context.setFillColor(color)
                if let path = roundedBounds(view.bounds, layer: layer) {
                    context.addPath(path)
                    context.fillPath()
                } else {
                    context.fill(view.bounds)
                }
            }
            let width = layer.borderWidth
            let inset = view.bounds.insetBy(dx: width / 2, dy: width / 2)
            if let border = layer.borderColor, width.isFinite, width > 0, !inset.isEmpty {
                let radius = max(0, min(layer.cornerRadius, min(view.bounds.width, view.bounds.height) / 2) - width / 2)
                let path = CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)
                context.setStrokeColor(border)
                context.setLineWidth(width)
                context.addPath(path)
                context.strokePath()
            }
        }
    }

    static func paint(_ layer: CALayer, of view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect,
                      opacity: CGFloat, windowHeight: CGFloat, scale: CGFloat) {
        let clip = deviceClip(clip, windowHeight: windowHeight, scale: scale)
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        WindowsCoreGraphics.draw(in: dc, clip: clip, transform: transform) { context in
            if let owner = view.layer, owner.masksToBounds {
                if let rounded = roundedBounds(view.bounds, layer: owner) { context.clip(to: rounded) }
                else { context.clip(to: view.bounds) }
            }
            if let owner = view.layer {
                // Backing-layer children share the NSView's coordinate space, including its bounds origin.
                guard let placement = owner.sublayerPlacement(in: view.bounds.size,
                                                               transform: owner.presentationSublayerTransform) else { return }
                context.concatenate(placement)
            }
            paintLayers(layer, in: context, opacity: opacity, flipped: view.isFlipped)
        }
    }

    static func renderLayer(_ layer: CALayer, in context: CGContext) {
        paintLayers(layer, in: context, opacity: 1, flipped: false,
                    frame: CGRect(origin: layer.bounds.origin, size: layer.presentationLayoutFrame.size))
    }

    private static func paintLayers(_ layer: CALayer, in context: CGContext, opacity: CGFloat, flipped: Bool,
                                    frame: CGRect? = nil) {
        guard !layer.isHidden, layer.presentationOpacity.isFinite, opacity > 0 else { return }
        let opacity = opacity * CGFloat(max(0, min(1, layer.presentationOpacity)))
        guard opacity > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let layout = frame ?? layer.presentationLayoutFrame
        let bounds = CGRect(origin: .zero, size: layout.size)
        // render(in:) receives the root's local coordinates. Sublayers use their own placement.
        let transform = frame == nil ? layer.presentationTransform : CATransform3DIdentity
        guard let placement = layer.placement(in: layout, transform: transform) else { return }
        context.concatenate(placement)
        if let mask = layer.mask {
            paintMaskedLayer(layer, mask: mask, bounds: bounds, opacity: opacity, flipped: flipped, context: context)
        } else {
            paintLayerBody(layer, bounds: bounds, opacity: opacity, flipped: flipped, context: context)
        }
    }

    private static func paintLayerBody(_ layer: CALayer, bounds: CGRect, opacity: CGFloat, flipped: Bool, context: CGContext) {
        context.setAlpha(opacity)
        let rounded = roundedBounds(bounds, layer: layer)
        if layer.masksToBounds {
            if let rounded { context.clip(to: rounded) }
            else { context.clip(to: bounds) }
        }
        if let fill = layer.backgroundColor {
            context.setFillColor(fill)
            if let rounded {
                context.addPath(rounded)
                context.fillPath()
            } else { context.fill(bounds) }
        }
        paintGradient(layer, in: bounds, flipped: flipped, opacity: opacity, context: context)
        paintBitmap(layer, in: bounds, flipped: flipped, opacity: opacity, context: context)
        context.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        if let shape = layer as? CAShapeLayer, let path = shape.path {
            if let fill = shape.fillColor {
                context.setFillColor(fill)
                context.addPath(path)
                context.fillPath(using: shape.fillRule)
            }
            if let stroke = shape.strokeColor, shape.lineWidth.isFinite, shape.lineWidth > 0 {
                context.setStrokeColor(stroke)
                context.setLineWidth(shape.lineWidth)
                context.setLineCap(shape.lineCap)
                context.addPath(path)
                context.strokePath()
            }
        }
        guard let sublayers = layer.sublayerPlacement(in: bounds.size, transform: layer.presentationSublayerTransform) else { return }
        context.concatenate(sublayers)
        for child in layer.orderedSublayers { paintLayers(child, in: context, opacity: opacity, flipped: flipped) }
    }

    private static func paintMaskedLayer(_ layer: CALayer, mask: CALayer, bounds: CGRect, opacity: CGFloat,
                                         flipped: Bool, context: CGContext) {
        guard let size = LayerRasterSize(bounds.size, transform: context.ctm) else { return }
        func surface() -> CGContext? {
            guard let bitmap = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            if flipped { bitmap.translateBy(x: 0, y: CGFloat(size.height)) }
            bitmap.scaleBy(x: CGFloat(size.width) / bounds.width,
                           y: CGFloat(size.height) / bounds.height * (flipped ? -1 : 1))
            return bitmap
        }
        guard let coverage = surface(), let content = surface() else { return }
        coverage.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        paintLayers(mask, in: coverage, opacity: 1, flipped: flipped)
        guard let maskImage = coverage.makeImage() else { return }
        paintLayerBody(layer, bounds: bounds, opacity: 1, flipped: flipped, context: content)
        guard let image = content.makeImage() else { return }
        var pixels = image.windowsBGRA
        maskImage.windowsBGRA.withUnsafeBytes { (mask: UnsafeRawBufferPointer) in
            pixels.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                for index in stride(from: 0, to: output.count, by: 4) {
                    let alpha = Int(mask[index + 3])
                    for channel in 0..<4 {
                        output[index + channel] = UInt8((Int(output[index + channel]) * alpha + 127) / 255)
                    }
                }
            }
        }
        drawLayerPixels(pixels, size: size, bounds: bounds, flipped: flipped, opacity: opacity, context: context)
    }

    private static func paintGradient(_ layer: CALayer, in bounds: CGRect, flipped: Bool, opacity: CGFloat, context: CGContext) {
        guard let gradient = layer as? CAGradientLayer,
              let raster = gradient.raster(in: bounds, transform: context.ctm, flipped: flipped) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if let rounded = roundedBounds(bounds, layer: layer) { context.clip(to: rounded) }
        drawLayerPixels(raster.pixels, size: raster.size, bounds: bounds, flipped: flipped, opacity: opacity, context: context)
    }

    private static func drawLayerPixels(_ pixels: Data, size: LayerRasterSize, bounds: CGRect, flipped: Bool, opacity: CGFloat,
                                        context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        orientBitmap(in: context, bounds: bounds, flipped: flipped)
        context.setAlpha(opacity)
        context.drawWindowsBGRA(pixels, width: size.width, height: size.height, in: bounds)
    }

    private static func orientBitmap(in context: CGContext, bounds: CGRect, flipped: Bool) {
        if flipped {
            context.translateBy(x: 0, y: bounds.minY + bounds.maxY)
            context.scaleBy(x: 1, y: -1)
        }
    }

    private static func roundedBounds(_ bounds: CGRect, layer: CALayer) -> CGPath? {
        let radius = min(layer.cornerRadius, min(bounds.width, bounds.height) / 2)
        return radius > 0 ? CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil) : nil
    }

    private static func paintBitmap(_ layer: CALayer, in bounds: CGRect, flipped: Bool, opacity: CGFloat, context: CGContext) {
        guard let bitmap = layer.contentsBitmap else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if layer.masksToBounds {
            if let rounded = roundedBounds(bounds, layer: layer) { context.clip(to: rounded) }
            else { context.clip(to: bounds) }
        }
        orientBitmap(in: context, bounds: bounds, flipped: flipped)
        context.setAlpha(opacity)
        bitmap.draw(in: bounds, scale: layer.contentsScale, gravity: layer.contentsGravity, context: context)
    }

    static func maskRegion(_ mask: CALayer, of view: NSView, windowHeight: CGFloat, scale: CGFloat,
                           composited: Bool = true) -> HRGN? {
        let frame = mask.presentationLayoutFrame
        guard let placement = mask.placement(in: frame, transform: mask.presentationTransform),
              let device = deviceTransform(of: view, windowHeight: windowHeight, scale: scale, composited: composited) else { return nil }
        let transform = placement.concatenating(device)
        let path: CGPath?
        let fillRule: CGPathFillRule
        if let shape = mask as? CAShapeLayer {
            path = (shape.fillColor?.alpha ?? 0) > 0 ? shape.path : nil
            fillRule = shape.fillRule
        } else {
            let bounds = CGRect(origin: .zero, size: frame.size)
            path = (mask.backgroundColor?.alpha ?? 0) > 0 && !bounds.isEmpty
                ? CGPath(roundedRect: bounds, cornerWidth: mask.cornerRadius, cornerHeight: mask.cornerRadius, transform: nil) : nil
            fillRule = .winding
        }
        return graphicsRegion(!mask.isHidden && mask.presentationOpacity > 0 ? path : nil,
                              transform: transform, fillRule: fillRule)
    }

    private static func graphicsRegion(_ path: CGPath?, transform: CGAffineTransform, fillRule: CGPathFillRule) -> HRGN? {
        let outlines = path?.flattened(tolerance: 0.2, transform: transform).filter { $0.count >= 3 } ?? []
        var points: [POINT] = []
        var sizes: [Int32] = []
        for outline in outlines {
            guard let count = Int32(exactly: outline.count), outline.allSatisfy({
                abs($0.x) < CGFloat(Int32.max) && abs($0.y) < CGFloat(Int32.max)
            }) else { return nil }
            sizes.append(count)
            points += outline.map { POINT(x: Int32($0.x.rounded()), y: Int32($0.y.rounded())) }
        }
        guard let count = Int32(exactly: sizes.count) else { return nil }
        return points.isEmpty ? CreateRectRgn(0, 0, 0, 0) :
            CreatePolyPolygonRgn(&points, &sizes, count, fillRule == .evenOdd ? ALTERNATE : WINDING)
    }

    static func pushMask(_ mask: CALayer, of view: NSView, in dc: UnsafeMutableRawPointer,
                         windowHeight: CGFloat, scale: CGFloat, composited: Bool = true) -> Int32? {
        guard let region = maskRegion(mask, of: view, windowHeight: windowHeight, scale: scale,
                                      composited: composited) else { return nil }
        return pushRegion(region, in: dc)
    }

    static func pushBoundsClip(_ view: NSView, in dc: UnsafeMutableRawPointer, windowHeight: CGFloat, scale: CGFloat) -> Int32? {
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return nil }
        let radius = view.layer?.masksToBounds == true ? view.layer?.cornerRadius ?? 0 : 0
        let path = CGPath(roundedRect: view.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        guard let region = graphicsRegion(path, transform: transform, fillRule: .winding) else { return nil }
        return pushRegion(region, in: dc)
    }

    private static func pushRegion(_ region: HRGN, in dc: UnsafeMutableRawPointer) -> Int32? {
        defer { _ = DeleteObject(region) }
        let native = dc.assumingMemoryBound(to: HDC__.self)
        let saved = SaveDC(native)
        guard saved != 0 else { return nil }
        guard ExtSelectClipRgn(native, region, RGN_AND) != ERROR else {
            _ = RestoreDC(native, saved)
            return nil
        }
        return saved
    }

    static func popMask(_ state: Int32, in dc: UnsafeMutableRawPointer) {
        _ = RestoreDC(dc.assumingMemoryBound(to: HDC__.self), state)
    }

    private static func deviceClip(_ clip: NSRect, windowHeight: CGFloat, scale: CGFloat) -> CGRect {
        CGRect(x: clip.minX * scale, y: (windowHeight - clip.maxY) * scale,
               width: clip.width * scale, height: clip.height * scale)
    }

    private static func deviceTransform(of view: NSView, windowHeight: CGFloat, scale: CGFloat,
                                        composited: Bool = true) -> CGAffineTransform? {
        let device = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: windowHeight * scale)
        if composited { return view.backingGeometry()?.transform.concatenating(device) }
        let origin = view.convert(.zero as CGPoint, to: nil)
        let x = view.convert(CGPoint(x: 1, y: 0), to: nil)
        let y = view.convert(CGPoint(x: 0, y: 1), to: nil)
        return CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y, c: y.x - origin.x, d: y.y - origin.y,
                                 tx: origin.x, ty: origin.y).concatenating(device)
    }
    #endif
}
