import Foundation
@_spi(WindowsDrawing) import CoreGraphics

public protocol CALayerDelegate: AnyObject {}
extension NSView: CALayerDelegate {}

open class CALayer {
    public var name: String?
    public weak var delegate: (any CALayerDelegate)?
    public var isOpaque = false { didSet { propertyChanged("opaque") } }
    public var isGeometryFlipped = false { didSet { propertyChanged("geometryFlipped") } }
    open func contentsAreFlipped() -> Bool { isGeometryFlipped }
    public var filters: [Any]? { didSet { propertyChanged("filters") } }
    public var compositingFilter: Any? { didSet { propertyChanged("compositingFilter") } }
    private var customValues: [String: Any] = [:]
    private weak var presentationParent: CALayer?

    public var actions: [String: any CAAction]?

    // A dictionary entry replaces the implicit action for just this property.
    // NSNull explicitly suppresses it. Explicit add(_:forKey:) remains independent.
    @discardableResult
    func useDefaultAction(for key: String) -> Bool {
        guard !CATransaction.disableActions() else { return false }
        guard let action = actions?[key] else { return true }
        if !(action is NSNull) { action.run(forKey: key, object: self, arguments: nil) }
        return false
    }

    public enum CornerCurve { case circular, continuous }
    public var contents: Any? {
        didSet { useDefaultAction(for: "contents"); refreshBitmap() }
    }
    public var contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1) {
        didSet { if contentsCenter != oldValue { useDefaultAction(for: "contentsCenter"); refreshBitmap() } }
    }
    public var contentsGravity: CALayerContentsGravity = .resize { didSet { propertyChanged("contentsGravity") } }
    public var contentsScale: CGFloat = 1 { didSet { propertyChanged("contentsScale") } }
    private(set) var contentsBitmap: LayerBitmap?

    private func refreshBitmap() {
        contentsBitmap = LayerBitmap(contents, center: contentsCenter)
        invalidate()
    }

    public var backgroundColor: CGColor? { didSet { propertyChanged("backgroundColor") } }
    public var borderColor: CGColor? { didSet { propertyChanged("borderColor") } }
    public var borderWidth: CGFloat = 0 { didSet { propertyChanged("borderWidth") } }
    public var cornerRadius: CGFloat = 0 { didSet { propertyChanged("cornerRadius") } }
    public var cornerCurve: CornerCurve = .circular { didSet { propertyChanged("cornerCurve") } }
    public var maskedCorners: CACornerMask = .all { didSet { if maskedCorners != oldValue { propertyChanged("maskedCorners") } } }
    public var shadowColor: CGColor? = CGColor(gray: 0, alpha: 1) { didSet { propertyChanged("shadowColor") } }
    public var shadowOpacity: Float = 0 { didSet { propertyChanged("shadowOpacity") } }
    public var shadowRadius: CGFloat = 3 { didSet { propertyChanged("shadowRadius") } }
    public var shadowOffset = CGSize(width: 0, height: -3) { didSet { propertyChanged("shadowOffset") } }
    private var modelShadowPath: CGPath?
    public var shadowPath: CGPath? {
        get { modelShadowPath }
        set {
            modelShadowPath = newValue?.copy()
            cachedShadow = nil
            propertyChanged("shadowPath")
        }
    }
    var cachedShadow: LayerShadowRaster?

    public var masksToBounds = false { didSet { propertyChanged("masksToBounds") } }
    private var modelBounds: CGRect = .zero
    private var modelPosition: CGPoint = .zero
    public var bounds: CGRect {
        get { modelBounds }
        set {
            guard newValue != modelBounds else { return }
            let from = boundsTransition?.value ?? modelBounds
            modelBounds = newValue
            boundsTransition = useDefaultAction(for: "bounds") ? CATransaction.animate(
                from: from, to: newValue, interpolate: Self.move, redraw: { [weak self] in self?.invalidate() }) : nil
            invalidate()
        }
    }
    public var position: CGPoint {
        get { modelPosition }
        set {
            guard newValue != modelPosition else { return }
            let from = positionTransition?.value ?? modelPosition
            modelPosition = newValue
            positionTransition = useDefaultAction(for: "position") ? CATransaction.animate(
                from: from, to: newValue, interpolate: { a, b, t in
                    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                }, redraw: { [weak self] in self?.invalidate() }) : nil
            invalidate()
        }
    }
    public var anchorPoint = CGPoint(x: 0.5, y: 0.5) {
        didSet { propertyChanged("anchorPoint") }
    }
    public var transform = CATransform3DIdentity { didSet { if transform != oldValue { propertyChanged("transform") } } }
    public var sublayerTransform = CATransform3DIdentity { didSet { if sublayerTransform != oldValue { propertyChanged("sublayerTransform") } } }

    public func affineTransform() -> CGAffineTransform { CATransform3DGetAffineTransform(transform) }

    public func setAffineTransform(_ transform: CGAffineTransform) {
        self.transform = CATransform3DMakeAffineTransform(transform)
    }

    public var frame: CGRect {
        get {
            let layout = Self.frame(position: position, size: bounds.size, anchor: anchorPoint)
            guard let placement = placement(in: layout, transform: transform) else { return .null }
            return CGRect(origin: .zero, size: bounds.size).applying(placement)
        }
        set {
            let old = Self.frame(position: position, size: bounds.size, anchor: anchorPoint)
            guard newValue != old else { return }
            bounds.size = newValue.size
            position = CGPoint(x: newValue.minX + newValue.width * anchorPoint.x,
                               y: newValue.minY + newValue.height * anchorPoint.y)
        }
    }
    private var positionTransition: LayerTransition<CGPoint>?
    private var boundsTransition: LayerTransition<CGRect>?

    var presentationFrame: CGRect {
        let layout = presentationLayoutFrame
        guard let placement = placement(in: layout, transform: presentationTransform) else { return .null }
        return CGRect(origin: .zero, size: layout.size).applying(placement)
    }

    var presentationLayoutFrame: CGRect {
        let state = presentationGeometry()
        return Self.frame(position: state.position, size: state.bounds.size, anchor: anchorPoint)
    }

    func placement(in layout: CGRect, transform: CATransform3D) -> CGAffineTransform? {
        if transform == CATransform3DIdentity { return CGAffineTransform(translationX: layout.minX, y: layout.minY) }
        guard let affine = transform.planarAffine else { return nil }
        let x = layout.width * anchorPoint.x
        let y = layout.height * anchorPoint.y
        return CGAffineTransform(translationX: -x, y: -y)
            .concatenating(affine)
            .concatenating(CGAffineTransform(translationX: layout.minX + x, y: layout.minY + y))
    }

    func sublayerPlacement(in size: CGSize, transform: CATransform3D) -> CGAffineTransform? {
        if transform == CATransform3DIdentity { return .identity }
        guard let affine = transform.planarAffine else { return nil }
        let x = bounds.minX + size.width * anchorPoint.x
        let y = bounds.minY + size.height * anchorPoint.y
        return CGAffineTransform(translationX: -x, y: -y)
            .concatenating(affine)
            .concatenating(CGAffineTransform(translationX: x, y: y))
    }

    public func hitTest(_ point: CGPoint) -> CALayer? {
        let layout = Self.frame(position: position, size: bounds.size, anchor: anchorPoint)
        guard !isHidden, opacity > 0, let affine = placement(in: layout, transform: transform),
              affine.a * affine.d - affine.b * affine.c != 0 else { return nil }
        let local = point.applying(affine.inverted())
        guard CGRect(origin: .zero, size: bounds.size).contains(local) else { return nil }
        if let geometry = sublayerPlacement(in: bounds.size, transform: sublayerTransform),
           geometry.a * geometry.d - geometry.b * geometry.c != 0 {
            let coordinates = CGPoint(x: local.x + bounds.minX, y: local.y + bounds.minY).applying(geometry.inverted())
            for child in orderedSublayers.reversed() {
                if let hit = child.hitTest(coordinates) { return hit }
            }
        }
        return self
    }

    private func presentationGeometry() -> (position: CGPoint, bounds: CGRect) {
        var bounds = boundsTransition?.value ?? self.bounds
        var position = positionTransition?.value ?? self.position
        if let animatedBounds = animationSample(for: .bounds)?.rect { bounds = animatedBounds }
        if let animatedPosition = animationSample(for: .position)?.point { position = animatedPosition }
        if let height = animationValue(for: .height) { bounds.size.height = max(0, height) }
        if let width = animationValue(for: .width) { bounds.size.width = max(0, width) }
        if let x = animationValue(for: .positionX) { position.x = x }
        return (position, bounds)
    }

    private static func frame(position: CGPoint, size: CGSize, anchor: CGPoint) -> CGRect {
        CGRect(x: position.x - size.width * anchor.x, y: position.y - size.height * anchor.y,
               width: size.width, height: size.height)
    }

    private static func move(_ from: CGRect, _ to: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(x: from.minX + (to.minX - from.minX) * progress, y: from.minY + (to.minY - from.minY) * progress,
               width: from.width + (to.width - from.width) * progress, height: from.height + (to.height - from.height) * progress)
    }
    public var zPosition: CGFloat = 0 { didSet { propertyChanged("zPosition") } }
    private var modelOpacity: Float = 1
    public var opacity: Float {
        get { modelOpacity }
        set {
            guard newValue != modelOpacity else { return }
            let from = opacityTransition?.value ?? modelOpacity
            modelOpacity = newValue
            opacityTransition = useDefaultAction(for: "opacity") ? CATransaction.animate(from: from, to: newValue,
                interpolate: { $0 + ($1 - $0) * Float($2) }, redraw: { [weak self] in self?.invalidate() }) : nil
            invalidate()
        }
    }
    private var opacityTransition: LayerTransition<Float>?
    var presentationOpacity: Float {
        if let explicit = animationValue(for: .opacity) { return Float(explicit) }
        return opacityTransition?.value ?? opacity
    }

    private var animations: [LayerPlayback] = []

    fileprivate func animationValue(for property: LayerAnimationProperty) -> CGFloat? {
        animationSample(for: property)?.scalar
    }

    private func animationSample(for property: LayerAnimationProperty) -> LayerAnimationValue? {
        animations.reversed().lazy.compactMap { $0.value(for: property) }.first
    }

    var presentationTransform: CATransform3D {
        var result = animationSample(for: .transform)?.matrix ?? transform
        if let angle = animationValue(for: .rotationZ) {
            let difference = angle - atan2(result.m12, result.m11)
            let translation = (result.m41, result.m42, result.m43)
            result = CATransform3DConcat(result, CATransform3DMakeRotation(difference, 0, 0, 1))
            (result.m41, result.m42, result.m43) = translation
        }
        if let scale = animationValue(for: .scale) {
            let baseline = hypot(result.m11, result.m12)
            if baseline > 0 { result = CATransform3DScale(result, scale / baseline, scale / baseline, 1) }
        }
        if let x = animationValue(for: .translationX) { result.m41 = x }
        if let y = animationValue(for: .translationY) { result.m42 = y }
        return result
    }

    var presentationSublayerTransform: CATransform3D {
        var result = animationSample(for: .sublayerTransform)?.matrix ?? sublayerTransform
        if let y = animationValue(for: .sublayerTranslationY) { result.m42 = y }
        return result
    }

    public func value(forKey key: String) -> Any? {
        value(forKeyPath: key)
    }

    public func value(forKeyPath keyPath: String) -> Any? {
        switch keyPath {
        case "transform.rotation.z": return atan2(transform.m12, transform.m11)
        case "transform.scale": return hypot(transform.m11, transform.m12)
        case "transform.translation.x": return transform.m41
        case "transform.translation.y": return transform.m42
        case "sublayerTransform.translation.y": return sublayerTransform.m42
        case "strokeStart": return (self as? CAShapeLayer)?.strokeStart
        case "strokeEnd": return (self as? CAShapeLayer)?.strokeEnd
        case "fillColor": return (self as? CAShapeLayer)?.fillColor
        case "strokeColor": return (self as? CAShapeLayer)?.strokeColor
        case "lineWidth": return (self as? CAShapeLayer)?.lineWidth
        case "colors": return (self as? CAGradientLayer)?.colors
        case "locations": return (self as? CAGradientLayer)?.locations
        case "opacity": return opacity
        case "shadowOpacity": return shadowOpacity
        case "shadowRadius": return shadowRadius
        case "shadowOffset": return shadowOffset
        case "shadowColor": return shadowColor
        case "backgroundColor": return backgroundColor
        case "borderColor": return borderColor
        case "borderWidth": return borderWidth
        case "cornerRadius": return cornerRadius
        case "bounds": return bounds
        case "bounds.size": return bounds.size
        case "bounds.size.width": return bounds.width
        case "bounds.size.height": return bounds.height
        case "position": return position
        case "position.x": return position.x
        case "position.y": return position.y
        case "frame": return frame
        case "zPosition": return zPosition
        case "hidden", "isHidden": return isHidden
        case "transform": return transform
        case "sublayerTransform": return sublayerTransform
        default: return customValues[keyPath]
        }
    }

    public func setValue(_ value: Any?, forKey key: String) {
        setValue(value, forKeyPath: key)
    }

    public func setValue(_ value: Any?, forKeyPath keyPath: String) {
        func cgFloat(_ v: Any?) -> CGFloat? {
            if let f = v as? CGFloat { return f }
            if let d = v as? Double { return CGFloat(d) }
            if let f = v as? Float { return CGFloat(f) }
            if let n = v as? NSNumber { return CGFloat(n.doubleValue) }
            return nil
        }
        switch keyPath {
        case "opacity": if let f = cgFloat(value) { opacity = Float(f) }
        case "shadowOpacity": if let f = cgFloat(value) { shadowOpacity = Float(f) }
        case "shadowRadius": if let f = cgFloat(value) { shadowRadius = f }
        case "shadowOffset": if let s = value as? CGSize { shadowOffset = s }
        case "shadowColor": shadowColor = value as? CGColor
        case "backgroundColor": backgroundColor = value as? CGColor
        case "borderColor": borderColor = value as? CGColor
        case "borderWidth": if let f = cgFloat(value) { borderWidth = f }
        case "cornerRadius": if let f = cgFloat(value) { cornerRadius = f }
        case "bounds": if let r = value as? CGRect { bounds = r }
        case "bounds.size": if let s = value as? CGSize { bounds.size = s }
        case "bounds.size.width": if let f = cgFloat(value) { bounds.size.width = f }
        case "bounds.size.height": if let f = cgFloat(value) { bounds.size.height = f }
        case "position": if let p = value as? CGPoint { position = p }
        case "position.x": if let f = cgFloat(value) { position.x = f }
        case "position.y": if let f = cgFloat(value) { position.y = f }
        case "frame": if let r = value as? CGRect { frame = r }
        case "zPosition": if let f = cgFloat(value) { zPosition = f }
        case "hidden", "isHidden": if let b = value as? Bool { isHidden = b }
        case "transform": if let t = CATransform3D(animationValue: value) { transform = t }
        case "sublayerTransform": if let t = CATransform3D(animationValue: value) { sublayerTransform = t }
        case "strokeStart": if let s = self as? CAShapeLayer, let f = cgFloat(value) { s.strokeStart = f }
        case "strokeEnd": if let s = self as? CAShapeLayer, let f = cgFloat(value) { s.strokeEnd = f }
        case "fillColor": if let s = self as? CAShapeLayer { s.fillColor = value as? CGColor }
        case "strokeColor": if let s = self as? CAShapeLayer { s.strokeColor = value as? CGColor }
        case "lineWidth": if let s = self as? CAShapeLayer, let f = cgFloat(value) { s.lineWidth = f }
        case "colors": if let g = self as? CAGradientLayer { g.colors = value as? [Any] }
        case "locations": if let g = self as? CAGradientLayer { g.locations = value as? [NSNumber] }
        default:
            if let value { customValues[keyPath] = value }
            else { customValues.removeValue(forKey: keyPath) }
        }
    }

    public func animation(forKey key: String) -> CAAnimation? { animations.last { $0.key == key }?.animation }

    public func animationKeys() -> [String]? {
        let keys = animations.compactMap(\.key)
        return keys.isEmpty ? nil : keys
    }

    public func add(_ animation: CAAnimation, forKey key: String?) {
        guard Thread.isMainThread,
              let player = LayerPlayback(animation, key: key, values: animationEndpoints(for:)) else { return }
        if let key { removeAnimation(forKey: key) }
        animations.append(player)
        player.schedule(redraw: { [weak self] in self?.invalidate() }) { [weak self, weak player] in
            self?.animations.removeAll { $0 === player }
        }
        invalidate()
    }

    private func animationEndpoints(for property: LayerAnimationProperty) -> (LayerAnimationValue, LayerAnimationValue)? {
        switch property {
        case .opacity: return (.scalar(CGFloat(presentationOpacity)), .scalar(CGFloat(opacity)))
        case .strokeStart:
            guard let shape = self as? CAShapeLayer else { return nil }
            return (.scalar(shape.presentationStrokeStart), .scalar(shape.strokeStart))
        case .strokeEnd:
            guard let shape = self as? CAShapeLayer else { return nil }
            return (.scalar(shape.presentationStrokeEnd), .scalar(shape.strokeEnd))
        case .bounds: return (.rect(presentationGeometry().bounds), .rect(bounds))
        case .position: return (.point(presentationGeometry().position), .point(position))
        case .width: return (.scalar(presentationGeometry().bounds.width), .scalar(bounds.width))
        case .height: return (.scalar(presentationGeometry().bounds.height), .scalar(bounds.height))
        case .positionX: return (.scalar(presentationGeometry().position.x), .scalar(position.x))
        case .transform: return (.matrix(presentationTransform), .matrix(transform))
        case .sublayerTransform: return (.matrix(presentationSublayerTransform), .matrix(sublayerTransform))
        default:
            guard let value = value(forKeyPath: property.rawValue) as? CGFloat else { return nil }
            let present = presentation()?.value(forKeyPath: property.rawValue) as? CGFloat ?? value
            return (.scalar(present), .scalar(value))
        }
    }

    public func removeAnimation(forKey key: String) {
        let retired = animations.filter { $0.key == key }
        animations.removeAll { $0.key == key }
        for player in retired { player.stop(finished: false) }
        invalidate()
    }

    public func removeAllAnimations() {
        let retired = animations
        animations.removeAll()
        for player in retired { player.stop(finished: false) }
        positionTransition = nil
        boundsTransition = nil
        opacityTransition = nil
        invalidate()
    }

    public func presentation() -> CALayer? {
        let viewFrame = presentedViewFrame?()
        let viewOpacity = presentedViewOpacity?()
        let shape = self as? CAShapeLayer
        let gradient = self as? CAGradientLayer
        guard viewFrame != nil || viewOpacity != nil || positionTransition != nil || boundsTransition != nil ||
              opacityTransition != nil || !animations.isEmpty || shape?.hasRunningStrokeTransition == true else { return nil }
        let layer: CALayer = shape?.snapshotShape() ?? gradient?.snapshotGradient() ?? CALayer(snapshot: ())
        let geometry = presentationGeometry()
        layer.modelBounds = geometry.bounds
        layer.modelPosition = geometry.position
        if let viewFrame {
            layer.modelBounds.size = viewFrame.size
            layer.modelPosition = CGPoint(x: viewFrame.minX + viewFrame.width * anchorPoint.x,
                                          y: viewFrame.minY + viewFrame.height * anchorPoint.y)
        }
        layer.anchorPoint = anchorPoint
        layer.modelOpacity = presentationOpacity * (viewOpacity ?? 1)
        layer.transform = presentationTransform
        layer.sublayerTransform = presentationSublayerTransform
        layer.isGeometryFlipped = isGeometryFlipped
        layer.name = name
        layer.presentationParent = superlayer
        return layer
    }

    public var isHidden = false { didSet { propertyChanged("hidden") } }
    public private(set) weak var superlayer: CALayer?
    private var children: [CALayer] = []
    public var sublayers: [CALayer]? { children.isEmpty ? nil : children }
    private weak var maskOwner: CALayer?
    private var maskingLayer: CALayer?
    public var mask: CALayer? {
        get { maskingLayer }
        set {
            if let newValue, !canAdopt(newValue) { return }
            maskingLayer?.maskOwner = nil
            newValue?.removeFromSuperlayer()
            newValue?.maskOwner?.mask = nil
            maskingLayer = newValue
            newValue?.maskOwner = self
            invalidate()
        }
    }

    var changed: (() -> Void)?
    var presentedViewFrame: (() -> CGRect?)?
    var presentedViewOpacity: (() -> Float?)?

    internal init(snapshot: Void) {}

    @preconcurrency @MainActor public init() {}

    @preconcurrency @MainActor public init(layer: Any) {
        if let source = layer as? CALayer {
            name = source.name
            isOpaque = source.isOpaque
            isGeometryFlipped = source.isGeometryFlipped
            contents = source.contents
            contentsCenter = source.contentsCenter
            contentsGravity = source.contentsGravity
            contentsScale = source.contentsScale
            backgroundColor = source.backgroundColor
            borderColor = source.borderColor
            borderWidth = source.borderWidth
            cornerRadius = source.cornerRadius
            cornerCurve = source.cornerCurve
            maskedCorners = source.maskedCorners
            shadowColor = source.shadowColor
            shadowOpacity = source.shadowOpacity
            shadowRadius = source.shadowRadius
            shadowOffset = source.shadowOffset
            modelShadowPath = source.modelShadowPath
            masksToBounds = source.masksToBounds
            modelBounds = source.modelBounds
            modelPosition = source.modelPosition
            anchorPoint = source.anchorPoint
            transform = source.transform
            sublayerTransform = source.sublayerTransform
            zPosition = source.zPosition
            modelOpacity = source.modelOpacity
            isHidden = source.isHidden
            filters = source.filters
            compositingFilter = source.compositingFilter
            customValues = source.customValues
        }
    }

    @preconcurrency @MainActor public required init?(coder: NSCoder) { return nil }

    open func layoutSublayers() {}
    open func preferredFrameSize() -> CGSize { bounds.size }

    public func convertTime(_ t: CFTimeInterval, from l: CALayer?) -> CFTimeInterval { t }
    public func convertTime(_ t: CFTimeInterval, to l: CALayer?) -> CFTimeInterval { t }

    private var effectiveParent: CALayer? { superlayer ?? presentationParent }

    private func transformToRoot() -> CGAffineTransform {
        var result = CGAffineTransform.identity
        var current: CALayer? = self
        while let node = current {
            let layout = Self.frame(position: node.position, size: node.bounds.size, anchor: node.anchorPoint)
            let local = CGAffineTransform(translationX: -node.bounds.minX, y: -node.bounds.minY)
            if let placed = node.placement(in: layout, transform: node.transform) {
                result = result.concatenating(local).concatenating(placed)
            }
            if let parent = node.effectiveParent,
               let sub = parent.sublayerPlacement(in: parent.bounds.size, transform: parent.sublayerTransform) {
                result = result.concatenating(sub)
            }
            current = node.effectiveParent
        }
        return result
    }

    public func convert(_ p: CGPoint, to l: CALayer?) -> CGPoint {
        if l === self { return p }
        let inRoot = p.applying(transformToRoot())
        guard let target = l else { return inRoot }
        let targetToRoot = target.transformToRoot()
        let det = targetToRoot.a * targetToRoot.d - targetToRoot.b * targetToRoot.c
        guard det != 0 else { return inRoot }
        return inRoot.applying(targetToRoot.inverted())
    }

    public func convert(_ p: CGPoint, from l: CALayer?) -> CGPoint {
        if l === self { return p }
        if let source = l { return source.convert(p, to: self) }
        let selfToRoot = transformToRoot()
        let det = selfToRoot.a * selfToRoot.d - selfToRoot.b * selfToRoot.c
        guard det != 0 else { return p }
        return p.applying(selfToRoot.inverted())
    }

    public func convert(_ r: CGRect, to l: CALayer?) -> CGRect {
        guard !r.isNull else { return .null }
        let a = convert(CGPoint(x: r.minX, y: r.minY), to: l)
        let b = convert(CGPoint(x: r.maxX, y: r.minY), to: l)
        let c = convert(CGPoint(x: r.minX, y: r.maxY), to: l)
        let d = convert(CGPoint(x: r.maxX, y: r.maxY), to: l)
        let left = min(a.x, b.x, c.x, d.x)
        let bottom = min(a.y, b.y, c.y, d.y)
        return CGRect(x: left, y: bottom, width: max(a.x, b.x, c.x, d.x) - left,
                      height: max(a.y, b.y, c.y, d.y) - bottom)
    }

    public func convert(_ r: CGRect, from l: CALayer?) -> CGRect {
        guard !r.isNull else { return .null }
        let a = convert(CGPoint(x: r.minX, y: r.minY), from: l)
        let b = convert(CGPoint(x: r.maxX, y: r.minY), from: l)
        let c = convert(CGPoint(x: r.minX, y: r.maxY), from: l)
        let d = convert(CGPoint(x: r.maxX, y: r.maxY), from: l)
        let left = min(a.x, b.x, c.x, d.x)
        let bottom = min(a.y, b.y, c.y, d.y)
        return CGRect(x: left, y: bottom, width: max(a.x, b.x, c.x, d.x) - left,
                      height: max(a.y, b.y, c.y, d.y) - bottom)
    }

    public func render(in context: CGContext) {
        NSGraphicsContext.renderLayer(self, in: context)
    }

    public func addSublayer(_ layer: CALayer) {
        insert(layer, at: children.count)
    }

    public func insertSublayer(_ layer: CALayer, at index: UInt32) {
        insert(layer, at: min(Int(index), children.count))
    }

    public func insertSublayer(_ layer: CALayer, above sibling: CALayer?) {
        let index = children.firstIndex { $0 === sibling }
        insert(layer, at: index.map { $0 + 1 } ?? children.count)
    }

    public func insertSublayer(_ layer: CALayer, below sibling: CALayer?) {
        let index = children.firstIndex { $0 === sibling }
        insert(layer, at: index ?? (sibling == nil ? 0 : children.count))
    }

    private func insert(_ layer: CALayer, at index: Int) {
        guard canAdopt(layer) else { return }
        if let oldIndex = children.firstIndex(where: { $0 === layer }) {
            // Quartz resolves the destination against the list before removing the child.
            let destination = oldIndex < index ? index - 1 : index
            guard destination != oldIndex else { return }
            children.remove(at: oldIndex)
            children.insert(layer, at: destination)
        } else {
            layer.removeFromSuperlayer()
            layer.maskOwner?.mask = nil
            layer.superlayer = self
            children.insert(layer, at: index)
        }
        invalidate()
    }

    public func removeFromSuperlayer() {
        guard let parent = superlayer else { return }
        superlayer = nil
        parent.children.removeAll { $0 === self }
        parent.invalidate()
    }

    private func canAdopt(_ layer: CALayer) -> Bool {
        var ancestor: CALayer? = self
        while let node = ancestor {
            if node === layer { return false }
            ancestor = node.superlayer ?? node.maskOwner
        }
        return true
    }

    func propertyChanged(_ key: String) {
        useDefaultAction(for: key)
        invalidate()
    }

    func invalidate() {
        changed?()
        (superlayer ?? maskOwner)?.invalidate()
    }

    var orderedSublayers: [CALayer] {
        children.enumerated().sorted { a, b in
            a.element.zPosition == b.element.zPosition ? a.offset < b.offset : a.element.zPosition < b.element.zPosition
        }.map(\.element)
    }
}

public final class CAShapeLayer: CALayer {
    public var path: CGPath? { didSet { propertyChanged("path") } }
    public var fillColor: CGColor? = NSColor.black.cgColor { didSet { propertyChanged("fillColor") } }
    public var strokeColor: CGColor? { didSet { propertyChanged("strokeColor") } }
    public var fillRule: CGPathFillRule = .winding { didSet { propertyChanged("fillRule") } }
    public var lineWidth: CGFloat = 1 { didSet { propertyChanged("lineWidth") } }
    public var lineCap: CGLineCap = .butt { didSet { propertyChanged("lineCap") } }
    public var lineJoin: CGLineJoin = .miter { didSet { propertyChanged("lineJoin") } }

    public var lineDashPattern: [NSNumber]? {
        didSet { if oldValue != lineDashPattern { propertyChanged("lineDashPattern") } }
    }
    public var lineDashPhase: CGFloat = 0 {
        didSet { if oldValue != lineDashPhase { propertyChanged("lineDashPhase") } }
    }

    func strokeOutline(_ path: CGPath, tolerance: CGFloat) -> CGPath? {
        guard let trimmed = path.strokePortion(from: presentationStrokeStart, to: presentationStrokeEnd,
                                               tolerance: tolerance) else { return nil }
        guard let lineDashPattern, !lineDashPattern.isEmpty else { return trimmed }
        return trimmed.dashedStrokePath(pattern: lineDashPattern.map { CGFloat($0.doubleValue) },
                                        phase: lineDashPhase, tolerance: tolerance)
    }

    private var modelStrokeStart: CGFloat = 0
    private var modelStrokeEnd: CGFloat = 1
    private var startTransition: LayerTransition<CGFloat>?
    private var endTransition: LayerTransition<CGFloat>?

    public var strokeStart: CGFloat {
        get { modelStrokeStart }
        set {
            guard newValue != modelStrokeStart else { return }
            let from = presentationStrokeStart
            modelStrokeStart = newValue
            startTransition = useDefaultAction(for: "strokeStart") ? animateStroke(from: from, to: newValue) : nil
            invalidate()
        }
    }

    public var strokeEnd: CGFloat {
        get { modelStrokeEnd }
        set {
            guard newValue != modelStrokeEnd else { return }
            let from = presentationStrokeEnd
            modelStrokeEnd = newValue
            endTransition = useDefaultAction(for: "strokeEnd") ? animateStroke(from: from, to: newValue) : nil
            invalidate()
        }
    }

    var presentationStrokeStart: CGFloat { animationValue(for: .strokeStart) ?? startTransition?.value ?? strokeStart }
    var presentationStrokeEnd: CGFloat { animationValue(for: .strokeEnd) ?? endTransition?.value ?? strokeEnd }

    fileprivate var hasRunningStrokeTransition: Bool {
        startTransition?.isFinished == false || endTransition?.isFinished == false
    }

    private func animateStroke(from: CGFloat, to: CGFloat) -> LayerTransition<CGFloat>? {
        guard from.isFinite, to.isFinite else { return nil }
        return CATransaction.animate(from: from, to: to, interpolate: { $0 + ($1 - $0) * $2 },
                                     redraw: { [weak self] in self?.invalidate() })
    }

    public override func removeAllAnimations() {
        startTransition = nil
        endTransition = nil
        super.removeAllAnimations()
    }

    public override func presentation() -> CAShapeLayer? { super.presentation() as? CAShapeLayer }

    fileprivate func snapshotShape() -> CAShapeLayer {
        let snapshot = CAShapeLayer(snapshot: ())
        snapshot.path = path
        snapshot.fillColor = fillColor
        snapshot.strokeColor = strokeColor
        snapshot.fillRule = fillRule
        snapshot.lineWidth = lineWidth
        snapshot.lineCap = lineCap
        snapshot.lineJoin = lineJoin
        snapshot.lineDashPattern = lineDashPattern
        snapshot.lineDashPhase = lineDashPhase
        snapshot.modelStrokeStart = presentationStrokeStart
        snapshot.modelStrokeEnd = presentationStrokeEnd
        return snapshot
    }
}

public struct NSViewLayerSnapshot {
    public let rect: NSRect
    public let clip: NSRect
    public let fill: NSColor?
    public let border: NSColor?
    public let borderWidth: CGFloat
    public let cornerRadius: CGFloat
    public let opacity: CGFloat
}

public final class NSAnimationContext {
    private static let threadKey = "Cra.AppKit.animation"
    public var duration: TimeInterval = 0.25
    public var timingFunction: CAMediaTimingFunction?
    public var allowsImplicitAnimation = false
    @_spi(WindowsHosting) public var animationDelay: TimeInterval = 0
    @_spi(WindowsHosting) public var repeatsAnimation = false
    @_spi(WindowsHosting) public var autoreversesAnimation = false
    private var usingAnimator = false

    static var active: NSAnimationContext? {
        Thread.current.threadDictionary[threadKey] as? NSAnimationContext
    }

    public static func runAnimationGroup(_ changes: (NSAnimationContext) -> Void, completionHandler: (() -> Void)? = nil) {
        let previous = active
        let context = NSAnimationContext()
        if let previous {
            context.duration = previous.duration
            context.timingFunction = previous.timingFunction
            context.allowsImplicitAnimation = previous.allowsImplicitAnimation
            context.animationDelay = previous.animationDelay
            context.repeatsAnimation = previous.repeatsAnimation
            context.autoreversesAnimation = previous.autoreversesAnimation
        }
        Thread.current.threadDictionary[threadKey] = context
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(completionHandler)
        changes(context)
        if let previous { Thread.current.threadDictionary[threadKey] = previous }
        else { Thread.current.threadDictionary.removeObject(forKey: threadKey) }
        CATransaction.commit()
    }

    func changesAreAnimated(in view: NSView) -> Bool {
        usingAnimator || (allowsImplicitAnimation && view.layer != nil)
    }

    func goThroughAnimator(_ change: () -> Void) {
        let previous = usingAnimator
        usingAnimator = true
        defer { usingAnimator = previous }
        change()
    }
}

public final class NSViewAnimator {
    private weak var view: NSView?
    init(_ view: NSView) { self.view = view }

    public var frame: NSRect {
        get { view?.frame ?? .zero }
        set {
            guard let view else { return }
            animate { view.frame = newValue }
        }
    }

    public var bounds: NSRect {
        get { view?.bounds ?? .zero }
        set {
            guard let view else { return }
            animate { view.bounds = newValue }
        }
    }

    public var alphaValue: CGFloat {
        get { view?.alphaValue ?? 0 }
        set {
            guard let view else { return }
            animate { view.alphaValue = newValue }
        }
    }

    public var isHidden: Bool {
        get { view?.isHidden ?? false }
        set {
            guard let view else { return }
            animate { view.isHidden = newValue }
        }
    }

    public func setBoundsOrigin(_ newOrigin: NSPoint) {
        guard let view else { return }
        animate { view.setBoundsOrigin(newOrigin) }
    }

    public func setFrameOrigin(_ newOrigin: NSPoint) {
        guard let view else { return }
        animate { view.setFrameOrigin(newOrigin) }
    }

    public func setFrameSize(_ newSize: NSSize) {
        guard let view else { return }
        animate { view.setFrameSize(newSize) }
    }

    private func animate(_ change: () -> Void) {
        if let context = NSAnimationContext.active { context.goThroughAnimator(change) }
        else { NSAnimationContext.runAnimationGroup { $0.goThroughAnimator(change) } }
    }

}
