@_exported import CoreGraphics
@_spi(WindowsDrawing) import CoreGraphics
import Foundation
#if os(Windows)
import WinSDK
#endif

public typealias NSImageInterpolation = CGInterpolationQuality

public enum NSCompositingOperation: UInt, Sendable {
    case clear, copy, sourceOver, sourceIn, sourceOut, sourceAtop
    case destinationOver, destinationIn, destinationOut, destinationAtop
    case xor, plusDarker, plusLighter
    case multiply, screen, overlay, darken, lighten
    case colorDodge, colorBurn, softLight, hardLight
    case difference, exclusion, hue, saturation, color, luminosity
}

public extension NSAffineTransform {
    func concat() {
        let s = transformStruct
        NSGraphicsContext.current?.cgContext.concatenate(
            CGAffineTransform(a: s.m11, b: s.m12, c: s.m21, d: s.m22, tx: s.tX, ty: s.tY)
        )
    }
}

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
    public let isFlipped: Bool
    let backingScale: CGFloat

    public var imageInterpolation: NSImageInterpolation {
        get { cgContext.interpolationQuality }
        set { cgContext.interpolationQuality = newValue }
    }

    public var compositingOperation: NSCompositingOperation = .sourceOver {
        didSet {
            cgContext.setBlendMode(compositingOperation == .clear ? .clear : .normal)
        }
    }

    public convenience init(cgContext: CGContext, flipped initialFlippedState: Bool) {
        self.init(cgContext, flipped: initialFlippedState)
    }

    private init(_ context: CGContext, flipped: Bool = false, backingScale: CGFloat? = nil) {
        cgContext = context
        isFlipped = flipped
        let transform = context.ctm
        self.backingScale = backingScale ?? max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
    }

    static func withCurrent<T>(_ context: CGContext, flipped: Bool = false, backingScale: CGFloat? = nil, _ draw: () -> T) -> T {
        let previous = current
        current = NSGraphicsContext(context, flipped: flipped, backingScale: backingScale)
        defer { current = previous }
        return draw()
    }

    #if os(Windows)
    public convenience init?(bitmapImageRep: NSBitmapImageRep) {
        guard let context = bitmapImageRep.context?.bitmapDrawingContext() else { return nil }
        let size = bitmapImageRep.size
        if size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite {
            context.scaleBy(x: CGFloat(bitmapImageRep.pixelsWide) / size.width,
                            y: CGFloat(bitmapImageRep.pixelsHigh) / size.height)
        }
        self.init(context)
    }

    static func paint(_ view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect, opacity: CGFloat,
                      windowHeight: CGFloat, scale: CGFloat, customDraw: (@MainActor () -> Void)? = nil) {
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        let deviceClip = deviceClip(clip, windowHeight: windowHeight, scale: scale)
        guard let geometry = view.backingGeometry() else { return }
        let dirty = clip.applying(geometry.transform.inverted())
        WindowsCoreGraphics.draw(in: dc, clip: deviceClip, transform: transform) { ctx in
            MainActor.assumeIsolated {
                paintViewContent(view, dirty: dirty, opacity: opacity, scale: scale, in: ctx, customDraw: customDraw)
            }
        }
    }

    @MainActor private static func paintViewContent(_ view: NSView, dirty: CGRect, opacity: CGFloat, scale: CGFloat,
                                                   in context: CGContext, customDraw: (@MainActor () -> Void)? = nil) {
        withCurrent(context, flipped: view.isFlipped, backingScale: scale) {
            if customDraw == nil, let layer = view.layer, !layer.isHidden {
                paintGradient(layer, in: view.drawnBounds, flipped: view.isFlipped, opacity: opacity, context: context)
                paintBitmap(layer, in: view.drawnBounds, flipped: view.isFlipped, opacity: opacity, context: context)
                paintText(layer, in: view.drawnBounds, flipped: view.isFlipped, opacity: opacity, context: context)
            }
            if opacity < 1 {
                context.setAlpha(opacity)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            if let customDraw { customDraw() }
            else { view.draw(dirty) }
            if opacity < 1 { context.endTransparencyLayer() }
        }
    }

    static func paintBacking(_ view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect, opacity: CGFloat,
                             windowHeight: CGFloat, scale: CGFloat) {
        guard let layer = view.layer, !layer.isHidden,
              let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        let bounds = view.drawnBounds
        var footprint = bounds
        let paintsLayerShadow = view.shadow == nil || layer.shadowPath != nil
        if paintsLayerShadow, let style = LayerShadowStyle(layer) {
            let source = shadowSource(layer, bounds: bounds)
            footprint = footprint.union(style.projection(of: source))
        }
        let deviceArea = deviceClip(clip, windowHeight: windowHeight, scale: scale).intersection(footprint.applying(transform))
        WindowsCoreGraphics.draw(in: dc, clip: deviceArea, transform: transform) { context in
            if paintsLayerShadow {
                paintLayerShadow(layer, bounds: bounds, opacity: opacity, flipped: view.isFlipped, context: context)
            }
            paintViewBacking(layer, bounds: bounds, opacity: opacity, in: context)
        }
    }

    private static func paintViewBacking(_ layer: CALayer, bounds: CGRect, opacity: CGFloat, in context: CGContext) {
        context.setAlpha(opacity)
        if let color = layer.backgroundColor {
            context.setFillColor(color)
            if let path = layer.cornerPath(in: bounds) {
                context.addPath(path)
                context.fillPath()
            } else { context.fill(bounds) }
        }
        paintBorder(layer, bounds: bounds, context: context)
    }

    static func paintShadow(of view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect,
                            opacity: CGFloat, windowHeight: CGFloat, scale: CGFloat) {
        let style: LayerShadowStyle?
        if let layer = view.layer {
            guard layer.shadowPath == nil, !layer.isHidden, let layerStyle = LayerShadowStyle(layer),
                  let transform = view.backingGeometry()?.transform else { return }
            let ratio = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
            style = LayerShadowStyle(color: layerStyle.color, offset: layerStyle.offset.applying(transform),
                                     radius: layerStyle.radius * ratio)
        } else if let shadow = view.shadow {
            style = LayerShadowStyle(color: shadow.shadowColor?.cgColor, offset: shadow.shadowOffset,
                                     radius: shadow.shadowBlurRadius)
        } else { return }
        guard let style else { return }
        let source = shadowCoverageBounds(of: view)
        let target = style.projection(of: source).intersection(clip)
        guard !target.isEmpty,
              let image = renderViewBitmap(view, in: source, scale: scale, includesOwnOpacity: false) else { return }
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: windowHeight * scale)
        let ink = CGColor(red: style.color.red, green: style.color.green, blue: style.color.blue,
                          alpha: style.color.alpha * opacity)
        WindowsCoreGraphics.draw(in: dc, clip: target.applying(transform), transform: transform) { context in
            context.projectShadow(offset: style.offset.applying(transform), blur: style.radius * scale, color: ink)
            context.drawWindowsBGRA(image.windowsBGRA, width: image.width, height: image.height, in: source)
        }
    }

    private static func shadowCoverageBounds(of view: NSView) -> CGRect {
        guard !view.isHidden, let transform = view.backingGeometry()?.transform else { return .null }
        let bounds = view.drawnBounds
        var extent = bounds.applying(transform)
        let layer = view.layer
        guard !view.clipsToBounds, layer?.masksToBounds != true, layer?.mask == nil else { return extent }
        for child in view.subviews { extent = extent.union(shadowCoverageBounds(of: child)) }
        if let layer, let placement = layer.sublayerPlacement(in: bounds.size, transform: layer.presentationSublayerTransform) {
            for child in layer.orderedSublayers where !child.isHidden {
                extent = extent.union(layerPaintBounds(child).applying(placement.concatenating(transform)))
            }
        }
        return extent
    }

    static func paintViewBitmapEffect(_ view: NSView, effect: ViewBitmapEffect, in dc: UnsafeMutableRawPointer,
                                      clip: CGRect, opacity: CGFloat, windowHeight: CGFloat, scale: CGFloat) {
        guard let bitmap = viewBitmapEffect(view, effect: effect, clip: clip, scale: scale) else { return }
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: windowHeight * scale)
        WindowsCoreGraphics.draw(in: dc, clip: bitmap.rect.intersection(clip).applying(transform), transform: transform) { context in
            context.setAlpha(opacity)
            context.draw(bitmap.image, in: bitmap.rect)
        }
    }

    private static func viewBitmapEffect(_ view: NSView, effect: ViewBitmapEffect, clip: CGRect, scale: CGFloat)
        -> (image: CGImage, rect: CGRect)? {
        switch effect {
        case .mask(let mask):
            return maskedViewBitmap(view, mask: mask, in: clip, scale: scale).map { ($0, clip) }
        case .layerMask(let mask):
            return layerMaskedViewBitmap(view, mask: mask, clip: clip, scale: scale)
        case .rotation:
            let rect = shadowCoverageBounds(of: view).intersection(clip)
            guard !rect.isEmpty else { return nil }
            return renderViewBitmap(view, in: rect, scale: scale, includesOwnOpacity: false,
                                    bypassesOwnBitmapEffect: true, rounding: .up,
                                    drawControl: paintCachedNativeControl).map { ($0, rect) }
        case .blur(let radius, let opaque):
            let coverage = shadowCoverageBounds(of: view)
            guard !coverage.isEmpty, !coverage.isInfinite else { return nil }
            let expansion = opaque ? 0 : radius * 3
            let maximum = coverage.insetBy(dx: -expansion, dy: -expansion)
            let extent = maximum.intersection(clip)
            guard !extent.isEmpty else { return nil }
            // Preserve the samples the convolution needs outside the current dirty rect.
            let rect = extent.insetBy(dx: -radius * 3, dy: -radius * 3).intersection(maximum)
            let filterScale = min(scale, 18 / radius)
            guard let source = renderViewBitmap(view, in: rect, scale: filterScale, includesOwnOpacity: false,
                                                bypassesOwnBitmapEffect: true, rounding: .up,
                                                drawControl: paintCachedNativeControl),
                  let image = source.applyingGaussianBlur(sigma: radius * CGFloat(source.width) / rect.width,
                                                          opaque: opaque) else { return nil }
            return (image, rect)
        }
    }

    /// Rasterize the mask in the same window-space crop as the view subtree.
    /// Unlike an HRGN, the resulting alpha preserves gradient fades.
    private static func layerMaskedViewBitmap(_ view: NSView, mask: CALayer, clip: CGRect, scale: CGFloat)
        -> (image: CGImage, rect: CGRect)? {
        guard let transform = view.backingGeometry()?.transform else { return nil }
        let maskBounds = layerPaintBounds(mask)
        let rect = maskBounds.applying(transform).intersection(clip)
        guard !rect.isEmpty, !rect.isInfinite,
              let size = LayerRasterSize(rect.size, transform: CGAffineTransform(scaleX: scale, y: scale), rounding: .up),
              let coverage = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                       bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        coverage.scaleBy(x: CGFloat(size.width) / rect.width, y: CGFloat(size.height) / rect.height)
        coverage.translateBy(x: -rect.minX, y: -rect.minY)
        coverage.concatenate(transform)
        paintLayers(mask, in: coverage, opacity: 1, flipped: view.isFlipped, castsShadows: false)
        guard let maskImage = coverage.makeImage(),
              let content = renderViewBitmap(view, in: rect, scale: scale, includesOwnOpacity: false,
                                             bypassesOwnBitmapEffect: true, rounding: .up,
                                             drawControl: paintCachedNativeControl),
              let pixels = applyingAlphaMask(maskImage, to: content) else { return nil }
        return (CGImage(width: content.width, height: content.height, alphaInfo: content.alphaInfo, windowsBGRA: pixels), rect)
    }

    private static func maskedViewBitmap(_ view: NSView, mask: NSView, in source: CGRect, scale: CGFloat) -> CGImage? {
        guard let ownerTransform = view.backingGeometry()?.transform,
              let maskTransform = mask.backingGeometry()?.transform else { return nil }
        let placement = maskTransform.inverted().concatenating(ownerTransform)
        mask.layoutSubtreeIfNeeded()
        guard let coverage = renderViewBitmap(mask, in: source, scale: scale, windowTransform: placement,
                                              rounding: .up, drawControl: paintCachedNativeControl),
              let content = renderViewBitmap(view, in: source, scale: scale, includesOwnOpacity: false,
                                             bypassesOwnBitmapEffect: true, rounding: .up,
                                             drawControl: paintCachedNativeControl),
              let pixels = applyingAlphaMask(coverage, to: content) else { return nil }
        return CGImage(width: content.width, height: content.height, alphaInfo: content.alphaInfo, windowsBGRA: pixels)
    }

    /// Draws the subtree into a crop in the destination's point space. The transform
    /// maps window coordinates to that space, which lets a cache use view coordinates.
    static func renderViewBitmap(_ view: NSView, in source: CGRect, scale: CGFloat,
                                 windowTransform: CGAffineTransform = .identity,
                                 includesOwnOpacity: Bool = true, bypassesOwnBitmapEffect: Bool = false,
                                 rounding: FloatingPointRoundingRule = .down,
                                 drawControl: (@MainActor (NSView, CGContext, CGFloat) -> Void)? = nil) -> CGImage? {
        let determinant = windowTransform.a * windowTransform.d - windowTransform.b * windowTransform.c
        guard determinant.isFinite, determinant != 0 else { return nil }
        let visible = source.applying(windowTransform.inverted())
        guard let size = LayerRasterSize(source.size, transform: CGAffineTransform(scaleX: scale, y: scale), rounding: rounding),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let xScale = CGFloat(size.width) / source.width
        let yScale = CGFloat(size.height) / source.height
        context.scaleBy(x: xScale, y: yScale)
        context.translateBy(x: -source.minX, y: -source.minY)
        context.clip(to: source)
        context.concatenate(windowTransform)

        func paint(_ clip: CGRect, relativeTo view: NSView, _ draw: (CGAffineTransform) -> Void) {
            guard let transform = view.backingGeometry()?.transform, !clip.isEmpty else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: clip)
            context.concatenate(transform)
            draw(transform)
        }

        MainActor.assumeIsolated {
            view.render(clip: visible, opacity: 1, includesOwnOpacity: includesOwnOpacity,
                        bypassesOwnBitmapEffect: bypassesOwnBitmapEffect, drawLayer: { layer in
                context.saveGState()
                context.clip(to: layer.clip)
                context.setAlpha(layer.opacity)
                let shape = CGPath(roundedRect: layer.rect, cornerWidth: layer.cornerRadius,
                                   cornerHeight: layer.cornerRadius, transform: nil)
                if let fill = layer.fill { context.setFillColor(fill.cgColor); context.addPath(shape); context.fillPath() }
                if let border = layer.border, layer.borderWidth > 0 {
                    context.setStrokeColor(border.cgColor); context.setLineWidth(layer.borderWidth)
                    context.addPath(shape); context.strokePath()
                }
                context.restoreGState()
            }, drawBacking: { item, clip, opacity in
                guard let layer = item.layer, !layer.isHidden else { return }
                paint(clip, relativeTo: item) { _ in paintViewBacking(layer, bounds: item.drawnBounds, opacity: opacity, in: context) }
            }, drawView: { item, clip, opacity in
                paint(clip, relativeTo: item) { transform in
                    paintViewContent(item, dirty: clip.applying(transform.inverted()), opacity: opacity,
                                     scale: max(xScale, yScale), in: context)
                    context.setAlpha(opacity)
                    drawControl?(item, context, max(xScale, yScale))
                }
            }, drawMaterial: { item, rect, clip, opacity in
                guard let material = item as? NSVisualEffectView else { return }
                context.saveGState()
                context.clip(to: clip)
                context.setFillColor(material.materialColor(highContrast: false).cgColor)
                context.setAlpha(opacity)
                context.fill(rect)
                context.restoreGState()
            }, drawBitmapEffect: { item, effect, clip, opacity in
                guard let bitmap = viewBitmapEffect(item, effect: effect, clip: clip, scale: max(xScale, yScale)) else { return }
                context.saveGState()
                context.clip(to: clip)
                context.setAlpha(opacity)
                context.draw(bitmap.image, in: bitmap.rect)
                context.restoreGState()
            }, drawSublayer: { owner, layer, clip, opacity in
                paint(clip, relativeTo: owner) { _ in
                    if let backing = owner.layer,
                       let placement = backing.sublayerPlacement(in: owner.drawnBounds.size, transform: backing.presentationSublayerTransform) {
                        context.concatenate(placement)
                    }
                    paintLayers(layer, in: context, opacity: opacity, flipped: owner.isFlipped, castsShadows: false)
                }
            }, pushLayerMask: { item, mask in
                guard let transform = item.backingGeometry()?.transform,
                      let geometry = maskGeometry(mask, transform: transform) else { return nil }
                context.saveGState()
                var placement = geometry.transform
                if let path = geometry.path?.copy(using: &placement) { context.clip(to: path, using: geometry.rule) }
                else { context.clip(to: .zero) }
                return 1
            }, pushBoundsClip: { item in
                guard var transform = item.backingGeometry()?.transform else { return nil }
                let rounded = item.layer.flatMap { $0.masksToBounds ? $0.cornerPath(in: item.drawnBounds) : nil }
                let path = rounded ?? CGPath(rect: item.drawnBounds, transform: nil)
                guard let shape = path.copy(using: &transform) else { return nil }
                context.saveGState()
                context.clip(to: shape)
                return 1
            }, popLayerMask: { _ in context.restoreGState() })
        }
        return context.makeImage()
    }

    static func paint(_ layer: CALayer, of view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect,
                      opacity: CGFloat, windowHeight: CGFloat, scale: CGFloat) {
        let clip = deviceClip(clip, windowHeight: windowHeight, scale: scale)
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale) else { return }
        WindowsCoreGraphics.draw(in: dc, clip: clip, transform: transform) { context in
            if let owner = view.layer, owner.masksToBounds {
                if let rounded = owner.cornerPath(in: view.drawnBounds) { context.clip(to: rounded) }
                else { context.clip(to: view.drawnBounds) }
            }
            if let owner = view.layer {
                // Backing-layer children share the NSView's coordinate space, including its bounds origin.
                guard let placement = owner.sublayerPlacement(in: view.drawnBounds.size,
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
                                    frame: CGRect? = nil, castsShadows: Bool = true) {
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
        if castsShadows { paintLayerShadow(layer, bounds: bounds, opacity: opacity, flipped: flipped, context: context) }
        paintLayerContent(layer, bounds: bounds, opacity: opacity, flipped: flipped, castsShadows: castsShadows, context: context)
    }

    private static func paintLayerContent(_ layer: CALayer, bounds: CGRect, opacity: CGFloat, flipped: Bool,
                                          castsShadows: Bool, context: CGContext) {
        if let mask = layer.mask {
            paintMaskedLayer(layer, mask: mask, bounds: bounds, opacity: opacity, flipped: flipped,
                             castsShadows: castsShadows, context: context)
        } else {
            paintLayerBody(layer, bounds: bounds, opacity: opacity, flipped: flipped,
                           castsShadows: castsShadows, context: context)
        }
    }

    private static func paintLayerBody(_ layer: CALayer, bounds: CGRect, opacity: CGFloat, flipped: Bool,
                                       castsShadows: Bool, context: CGContext) {
        context.setAlpha(opacity)
        let rounded = layer.cornerPath(in: bounds)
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
        paintText(layer, in: bounds, flipped: flipped, opacity: opacity, context: context)
        context.saveGState()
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
                context.setLineJoin(shape.lineJoin)
                let scale = max(hypot(context.ctm.a, context.ctm.b), hypot(context.ctm.c, context.ctm.d))
                let tolerance = min(0.04, 0.1 / max(1, scale))
                if let stroke = shape.strokeOutline(path, tolerance: tolerance) {
                    context.addPath(stroke)
                    context.strokePath()
                }
            }
        }
        if let sublayers = layer.sublayerPlacement(in: bounds.size, transform: layer.presentationSublayerTransform) {
            context.concatenate(sublayers)
            for child in layer.orderedSublayers { paintLayers(child, in: context, opacity: opacity, flipped: flipped, castsShadows: castsShadows) }
        }
        context.restoreGState()
        paintBorder(layer, bounds: bounds, context: context)
    }

    private static func paintMaskedLayer(_ layer: CALayer, mask: CALayer, bounds: CGRect, opacity: CGFloat,
                                         flipped: Bool, castsShadows: Bool, context: CGContext) {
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
        paintLayers(mask, in: coverage, opacity: 1, flipped: flipped, castsShadows: false)
        guard let maskImage = coverage.makeImage() else { return }
        paintLayerBody(layer, bounds: bounds, opacity: 1, flipped: flipped, castsShadows: castsShadows, context: content)
        guard let image = content.makeImage(), let pixels = applyingAlphaMask(maskImage, to: image) else { return }
        drawLayerPixels(pixels, size: size, bounds: bounds, flipped: flipped, opacity: opacity, context: context)
    }

    private static func applyingAlphaMask(_ maskImage: CGImage, to image: CGImage) -> Data? {
        guard maskImage.width == image.width, maskImage.height == image.height else { return nil }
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
        return pixels
    }

    private static func shadowSource(_ layer: CALayer, bounds: CGRect) -> CGRect {
        if let path = layer.shadowPath {
            return path.boundingBoxOfPath.offsetBy(dx: bounds.minX - layer.bounds.minX,
                                                    dy: bounds.minY - layer.bounds.minY)
        }
        return layerContentBounds(layer, bounds: bounds, includesShadows: false)
    }

    static func layerPaintBounds(_ layer: CALayer) -> CGRect {
        let layout = layer.presentationLayoutFrame
        let bounds = CGRect(origin: .zero, size: layout.size)
        guard let placement = layer.placement(in: layout, transform: layer.presentationTransform) else { return .null }
        var area = layerContentBounds(layer, bounds: bounds, includesShadows: true)
        if !layer.masksToBounds, let style = LayerShadowStyle(layer) {
            area = area.union(style.projection(of: shadowSource(layer, bounds: bounds)))
        }
        return area.applying(placement)
    }

    private static func layerContentBounds(_ layer: CALayer, bounds: CGRect, includesShadows: Bool) -> CGRect {
        guard !layer.masksToBounds, layer.mask == nil else { return bounds }
        var area = bounds.isEmpty ? CGRect.null : bounds
        if let shape = layer as? CAShapeLayer, let path = shape.path {
            let width = shape.strokeColor == nil || !shape.lineWidth.isFinite ? 0 : max(0, shape.lineWidth) / 2
            let art = path.boundingBoxOfPath.insetBy(dx: -width, dy: -width)
                .offsetBy(dx: bounds.minX - layer.bounds.minX, dy: bounds.minY - layer.bounds.minY)
            area = area.union(art)
        }
        if let transform = layer.sublayerPlacement(in: bounds.size, transform: layer.presentationSublayerTransform) {
            let intoBounds = CGAffineTransform(translationX: bounds.minX - layer.bounds.minX,
                                               y: bounds.minY - layer.bounds.minY)
            for child in layer.orderedSublayers where !child.isHidden && child.presentationOpacity > 0 {
                let layout = child.presentationLayoutFrame
                guard let placement = child.placement(in: layout, transform: child.presentationTransform) else { continue }
                let childBounds = CGRect(origin: .zero, size: layout.size)
                var art = layerContentBounds(child, bounds: childBounds, includesShadows: includesShadows)
                if includesShadows, !child.masksToBounds, let style = LayerShadowStyle(child) {
                    art = art.union(style.projection(of: shadowSource(child, bounds: childBounds)))
                }
                area = area.union(art.applying(placement.concatenating(transform).concatenating(intoBounds)))
            }
        }
        return area
    }

    private static func paintLayerShadow(_ layer: CALayer, bounds: CGRect, opacity: CGFloat, flipped: Bool, context: CGContext) {
        guard let style = LayerShadowStyle(layer), opacity > 0 else { return }
        let source = shadowSource(layer, bounds: bounds)
        let rect = style.projection(of: source)
        guard !rect.isNull, !rect.isEmpty else { return }
        let ratio = max(hypot(context.ctm.a, context.ctm.b), hypot(context.ctm.c, context.ctm.d))
        guard ratio.isFinite, ratio > 0 else { return }
        let scale = max(1, min(4, ratio))

        let image: CGImage
        if layer.shadowPath != nil, let cached = layer.cachedShadow, cached.style == style,
           cached.rect == rect, cached.scale == scale, cached.flipped == flipped {
            image = cached.image
        } else {
            guard let raster = rasterizeShadow(layer, bounds: bounds, source: source, rect: rect,
                                               style: style, scale: scale, flipped: flipped) else { return }
            image = raster
            if layer.shadowPath != nil {
                layer.cachedShadow = LayerShadowRaster(style: style, rect: rect, scale: scale, flipped: flipped, image: image)
            }
        }
        context.saveGState()
        defer { context.restoreGState() }
        if layer.masksToBounds {
            if let corner = layer.cornerPath(in: bounds) { context.clip(to: corner) }
            else { context.clip(to: bounds) }
        }
        orientBitmap(in: context, bounds: rect, flipped: flipped)
        context.setAlpha(opacity)
        context.drawWindowsBGRA(image.windowsBGRA, width: image.width, height: image.height, in: rect)
    }

    private static func rasterizeShadow(_ layer: CALayer, bounds: CGRect, source: CGRect, rect: CGRect,
                                        style: LayerShadowStyle, scale: CGFloat, flipped: Bool) -> CGImage? {
        func surface(_ area: CGRect) -> CGContext? {
            let scaling = CGAffineTransform(scaleX: scale, y: scale)
            guard let size = LayerRasterSize(area.size, transform: scaling),
                  let bitmap = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            if flipped { bitmap.translateBy(x: 0, y: CGFloat(size.height)) }
            bitmap.scaleBy(x: CGFloat(size.width) / area.width,
                           y: CGFloat(size.height) / area.height * (flipped ? -1 : 1))
            bitmap.translateBy(x: -area.minX, y: -area.minY)
            return bitmap
        }
        guard let target = surface(rect) else { return nil }
        let deviceOffset = style.offset.applying(target.ctm)
        target.projectShadow(offset: deviceOffset, blur: style.radius * abs(target.ctm.a), color: style.color)
        if let path = layer.shadowPath {
            target.translateBy(x: bounds.minX - layer.bounds.minX, y: bounds.minY - layer.bounds.minY)
            target.setFillColor(CGColor(gray: 1, alpha: 1))
            target.addPath(path)
            target.fillPath()
        } else {
            guard let coverage = surface(source) else { return nil }
            coverage.translateBy(x: bounds.minX, y: bounds.minY)
            paintLayerContent(layer, bounds: CGRect(origin: .zero, size: bounds.size), opacity: 1,
                              flipped: flipped, castsShadows: false, context: coverage)
            guard let image = coverage.makeImage() else { return nil }
            orientBitmap(in: target, bounds: source, flipped: flipped)
            target.drawWindowsBGRA(image.windowsBGRA, width: image.width, height: image.height, in: source)
        }
        return target.makeImage()
    }

    private static func paintGradient(_ layer: CALayer, in bounds: CGRect, flipped: Bool, opacity: CGFloat, context: CGContext) {
        guard let gradient = layer as? CAGradientLayer,
              let raster = gradient.raster(in: bounds, transform: context.ctm, flipped: flipped) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if let rounded = layer.cornerPath(in: bounds) { context.clip(to: rounded) }
        drawLayerPixels(raster.pixels, size: raster.size, bounds: bounds, flipped: flipped, opacity: opacity, context: context)
    }

    private static func paintText(_ layer: CALayer, in bounds: CGRect, flipped: Bool, opacity: CGFloat, context: CGContext) {
        guard let text = layer as? CATextLayer, let raster = text.raster(in: bounds.size, transform: context.ctm) else { return }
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

    private static func paintBorder(_ layer: CALayer, bounds: CGRect, context: CGContext) {
        let width = layer.borderWidth
        guard let border = layer.borderColor, width.isFinite, width > 0 else { return }
        let inset = width / 2
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard !rect.isEmpty else { return }
        let path = layer.cornerPath(in: bounds, inset: inset) ?? CGPath(rect: rect, transform: nil)
        context.setStrokeColor(border)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    private static func paintBitmap(_ layer: CALayer, in bounds: CGRect, flipped: Bool, opacity: CGFloat, context: CGContext) {
        guard let bitmap = layer.contentsBitmap else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if layer.masksToBounds {
            if let rounded = layer.cornerPath(in: bounds) { context.clip(to: rounded) }
            else { context.clip(to: bounds) }
        }
        orientBitmap(in: context, bounds: bounds, flipped: flipped)
        context.setAlpha(opacity)
        bitmap.draw(in: bounds, scale: layer.contentsScale, gravity: layer.contentsGravity, context: context)
    }

    /// An opaque gradient fills its bounds exactly and can use the native clip
    /// path, avoiding a full subtree raster on every window paint.
    static func isOpaqueGradientMask(_ layer: CALayer) -> Bool {
        guard let gradient = layer as? CAGradientLayer, !gradient.isHidden,
              gradient.presentationOpacity == 1, gradient.mask == nil,
              gradient.type == .axial, gradient.cornerRadius == 0,
              gradient.backgroundColor == nil, gradient.borderColor == nil,
              gradient.contents == nil, gradient.orderedSublayers.isEmpty,
              let colors = gradient.colors, !colors.isEmpty,
              colors.allSatisfy({ ($0 as? CGColor)?.alpha == 1 }) else { return false }
        if let locations = gradient.locations {
            let values = locations.map(\.doubleValue)
            guard values.count == colors.count, values.allSatisfy({ (0...1).contains($0) }),
                  zip(values, values.dropFirst()).allSatisfy({ $0 <= $1 }) else { return false }
        }
        let dx = gradient.endPoint.x - gradient.startPoint.x
        let dy = gradient.endPoint.y - gradient.startPoint.y
        guard [gradient.startPoint.x, gradient.startPoint.y, dx, dy].allSatisfy(\.isFinite) else { return false }
        return dx != 0 || dy != 0
    }

    static func maskRegion(_ mask: CALayer, of view: NSView, windowHeight: CGFloat, scale: CGFloat,
                           composited: Bool = true) -> HRGN? {
        guard let device = deviceTransform(of: view, windowHeight: windowHeight, scale: scale, composited: composited),
              let geometry = maskGeometry(mask, transform: device) else { return nil }
        return graphicsRegion(geometry.path, transform: geometry.transform, fillRule: geometry.rule)
    }

    private static func maskGeometry(_ mask: CALayer, transform: CGAffineTransform)
    -> (path: CGPath?, transform: CGAffineTransform, rule: CGPathFillRule)? {
        let frame = mask.presentationLayoutFrame
        guard let placement = mask.placement(in: frame, transform: mask.presentationTransform) else { return nil }
        let path: CGPath?
        let fillRule: CGPathFillRule
        if let shape = mask as? CAShapeLayer {
            path = (shape.fillColor?.alpha ?? 0) > 0 ? shape.path : nil
            fillRule = shape.fillRule
        } else if isOpaqueGradientMask(mask) {
            let bounds = CGRect(origin: .zero, size: frame.size)
            path = !bounds.isEmpty ? mask.cornerPath(in: bounds) ?? CGPath(rect: bounds, transform: nil) : nil
            fillRule = .winding
        } else {
            let bounds = CGRect(origin: .zero, size: frame.size)
            path = (mask.backgroundColor?.alpha ?? 0) > 0 && !bounds.isEmpty
                ? mask.cornerPath(in: bounds) ?? CGPath(rect: bounds, transform: nil) : nil
            fillRule = .winding
        }
        return (!mask.isHidden && mask.presentationOpacity > 0 ? path : nil,
                placement.concatenating(transform), fillRule)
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

    static func pushBoundsClip(_ view: NSView, in dc: UnsafeMutableRawPointer, windowHeight: CGFloat, scale: CGFloat,
                               composited: Bool = true) -> Int32? {
        guard let transform = deviceTransform(of: view, windowHeight: windowHeight, scale: scale, composited: composited) else { return nil }
        let rounded = view.layer.flatMap { $0.masksToBounds ? $0.cornerPath(in: view.drawnBounds) : nil }
        let path = rounded ?? CGPath(rect: view.drawnBounds, transform: nil)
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
        return view.backingGeometry(includesLayerTransforms: composited)?.transform.concatenating(device)
    }
    #endif
}
