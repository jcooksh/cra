@_spi(WindowsHosting) import AppKit
@_spi(WindowsDrawing) import CoreGraphics
import Dispatch
import Foundation
import Observation
import QuartzCore

private final class HostingImageView: NSImageView {
    var interpolation: CGInterpolationQuality = .default
    var tiles = false { didSet { if tiles != oldValue { needsDisplay = true } } }

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = interpolation
        if tiles, let image, image.size.width > 0, image.size.height > 0, !bounds.isEmpty {
            context.clip(to: bounds)
            let stepX = max(1, image.size.width)
            let stepY = max(1, image.size.height)
            var y = bounds.minY
            while y < bounds.maxY {
                var x = bounds.minX
                while x < bounds.maxX {
                    image.draw(in: NSRect(x: x, y: y, width: stepX, height: stepY))
                    x += stepX
                }
                y += stepY
            }
            return
        }
        super.draw(dirtyRect)
    }
}

private final class HostingButtonTarget {
    var invoke: (() -> Void)?
}

@MainActor private final class HostingMenuTarget {
    static let shared = HostingMenuTarget()
}

private final class HostingButton: NSButton, HostingMountContainer {
    var shortcut: KeyboardShortcut?
    private let hostedLabel = HostedMount()

    func setLabel(_ label: HostedPresentation?, disabled: Bool) {
        hostedLabel.render(label, in: self, disabled: disabled)
        needsLayout = true
    }

    func unmountHostedChildren() { hostedLabel.unmount() }

    override var fittingSize: NSSize { fittingSize(proposedWidth: nil, proposedHeight: nil) }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat?) -> NSSize {
        guard hostedLabel.isPresent else { return super.fittingSize }
        return hostedLabel.minimumSize(horizontal: true, proposedWidth: proposedWidth, proposedHeight: proposedHeight)
    }

    func expands(horizontal: Bool) -> Bool { hostedLabel.expands(horizontal: horizontal) }

    override func layout() {
        super.layout()
        hostedLabel.place(in: bounds)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    @MainActor override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEnabled, !event.isARepeat, let shortcut else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty {
            if shortcut == .defaultAction && (event.keyCode == 36 || event.keyCode == 76) {
                performClick(self)
                return true
            }
            if shortcut == .cancelAction && event.keyCode == 53 {
                performClick(self)
                return true
            }
        }
        var expected: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.command) { expected.insert(.command) }
        if shortcut.modifiers.contains(.control) { expected.insert(.control) }
        if shortcut.modifiers.contains(.option) { expected.insert(.option) }
        if shortcut.modifiers.contains(.shift) { expected.insert(.shift) }
        if flags == expected, let chars = event.charactersIgnoringModifiers?.lowercased(),
           chars == String(shortcut.key.character).lowercased() {
            performClick(self)
            return true
        }
        return false
    }
}

private extension Text {
    func nativeLabelFont(fallback: NSFont? = nil, weight inheritedWeight: NSFont.Weight? = nil) -> NSFont? {
        let base = nativeFont ?? fallback
        guard let weight = weight ?? inheritedWeight else { return base }
        return (base ?? .systemFont(ofSize: 13)).replacingWeight(weight)
    }

    func nativeAttributedLabel() -> NSAttributedString? {
        guard fragments != nil || underlined || struckThrough == true || tracking != nil || nativeFont?.usesSerif == true else { return nil }
        let value = NSMutableAttributedString(string: "")
        let color = textForegroundColor ?? (foreground == .secondary ? NSColor.secondaryLabelColor : .labelColor)
        for fragment in flattenedFragments {
            let font = fragment.nativeLabelFont(fallback: nativeFont, weight: weight) ?? .systemFont(ofSize: 13)
            let ink = fragment.textForegroundColor ?? fragment.foreground.map { $0 == .secondary ? NSColor.secondaryLabelColor : .labelColor } ?? color
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
            if underlined || fragment.underlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if fragment.struckThrough == true { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let spacing = fragment.tracking { attributes[.kern] = NSNumber(value: spacing) }
            value.append(NSAttributedString(string: fragment.string, attributes: attributes))
        }
        return value
    }
}

private final class HostingTextFieldDelegate: NSTextFieldDelegate {
    private weak var field: HostingTextField?

    init(field: HostingTextField) { self.field = field }

    func controlTextDidChange(_ notification: Notification) {
        guard let field else { return }
        field.text?.wrappedValue = field.stringValue
    }

    func controlTextDidBeginEditing(_ notification: Notification) { field?.focus?.update(true) }

    func controlTextDidEndEditing(_ notification: Notification) { field?.focus?.update(false) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == Selector("insertNewline:"), let submit = field?.submit else { return false }
        submit()
        return true
    }
}

private final class HostingTextField: NSTextField {
    var text: Binding<String>?
    var focus: HostedFocus?
    var submit: (() -> Void)?
    private var focusUpdatePending = false
    private lazy var editorDelegate = MainActor.assumeIsolated { HostingTextFieldDelegate(field: self) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        delegate = editorDelegate
    }

    required init?(coder: NSCoder) { return nil }

    func scheduleFocusUpdate() {
        guard focus != nil, !focusUpdatePending else { return }
        focusUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.focusUpdatePending = false
            guard let window = self.window, let focus = self.focus else { return }
            if self.isEditable && focus.isFocused() {
                if self.currentEditor() == nil { window.makeFirstResponder(self) }
            } else if self.currentEditor() != nil || window.firstResponder === self {
                window.makeFirstResponder(nil)
            }
        }
    }
}

private final class HostingDivider: NSView {
    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(NSColor.separatorColor.cgColor)
        context.fill(bounds)
    }

    override var fittingSize: NSSize { NSSize(width: 1, height: 1) }
}

@MainActor
private func makeHostedMenu(_ rows: [HostedMenuRow]) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for row in rows {
        guard let title = row.title else {
            menu.addItem(.separator())
            continue
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = row.isSelectable
        item.state = row.checked ? .on : .off
        item.image = row.image
        if !row.submenu.isEmpty {
            item.submenu = makeHostedMenu(row.submenu)
        } else if let action = row.action {
            item.target = HostingMenuTarget.shared
            item.representedObject = action
            item.action = Selector(HostingMenuTarget.self, sender: NSMenuItem.self) { _, sender in
                (sender.representedObject as? () -> Void)?()
            }
        }
        menu.addItem(item)
    }
    return menu
}

private final class HostingShapeView: NSView {
    private var shape: HostedShape? { didSet { needsDisplay = true } }
    private var colorTransition: WindowAnimation?
    private var presentedColor: NSColor?
    private var presentedLineWidth: CGFloat?

    private lazy var gradient = CAGradientLayer()
    private lazy var gradientStroke = CAShapeLayer()
    private var appliedGradient: HostedGradient?
    private var appliedGradientSize: CGSize?

    @MainActor func update(_ next: HostedShape, animation: Animation?) {
        let previous = shape
        shape = next
        if case .color(let from, let oldStroke) = previous?.paint, case .color(let to, let stroke) = next.paint {
            let oldWidth = oldStroke?.lineWidth
            let width = stroke?.lineWidth
            if from == to, oldWidth == width, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
            if let animation, animation.canPlay(in: self), (oldWidth == nil) == (width == nil) {
                let startColor = presentedColor ?? from
                let startWidth = presentedLineWidth ?? oldWidth
                presentedColor = startColor
                presentedLineWidth = startWidth
                colorTransition = WindowAnimation(duration: animation.duration, timing: animation.timing, delay: animation.delayTime,
                                                  repeats: animation.repeats, autoreverses: animation.autoreverses) {
                    [weak self] progress, finished in
                    guard let self else { return }
                    if finished { self.clearColorTransition() }
                    else {
                        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
                        self.presentedColor = NSColor(srgbRed: mix(startColor.redComponent, to.redComponent),
                                                      green: mix(startColor.greenComponent, to.greenComponent),
                                                      blue: mix(startColor.blueComponent, to.blueComponent),
                                                      alpha: mix(startColor.alphaComponent, to.alphaComponent))
                        if let startWidth, let width { self.presentedLineWidth = max(0, mix(startWidth, width)) }
                    }
                    self.needsDisplay = true
                }
                return
            }
        }
        clearColorTransition()
    }

    private func clearColorTransition() {
        colorTransition = nil
        presentedColor = nil
        presentedLineWidth = nil
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        hostedContextMenu == nil && hostedDrag == nil ? nil : super.hitTest(point)
    }

    override var fittingSize: NSSize { NSSize(width: 10, height: 10) }

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let shape, let context = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        let path = shape.path(bounds).native
        switch shape.paint {
        case .color(let color, let stroke):
            let color = presentedColor ?? color
            if let stroke {
                let lineWidth = presentedLineWidth ?? stroke.lineWidth
                guard lineWidth.isFinite, lineWidth > 0 else { return }
                let strokePath = stroke.dash.isEmpty ? path :
                    path.dashedStrokePath(pattern: stroke.dash, phase: stroke.dashPhase, tolerance: 0.05)
                guard let strokePath else { return }
                context.saveGState()
                context.addPath(strokePath)
                context.setLineWidth(lineWidth)
                context.setLineCap(stroke.lineCap)
                context.setLineJoin(stroke.lineJoin)
                context.setStrokeColor(color.cgColor)
                context.strokePath()
                context.restoreGState()
            } else {
                context.addPath(path)
                context.setFillColor(color.cgColor)
                context.fillPath()
            }
        case .gradient(let fill, let stroke):
            let strokeWidth = stroke?.lineWidth ?? 0
            guard strokeWidth.isFinite, strokeWidth >= 0, stroke == nil || strokeWidth > 0 else { return }
            let rect = path.boundingBoxOfPath.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
            guard !rect.isEmpty, !rect.isInfinite else { return }
            if fill != appliedGradient || appliedGradientSize != rect.size {
                fill.configure(gradient, size: rect.size)
                appliedGradient = fill
                appliedGradientSize = rect.size
            }
            gradient.frame = CGRect(origin: .zero, size: rect.size)
            context.compositeInDeviceColorSpace()
            context.saveGState()
            defer { context.restoreGState() }
            if let stroke {
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -rect.minX, ty: rect.maxY)
                gradientStroke.frame = gradient.bounds
                gradientStroke.path = path.copy(using: &transform)
                gradientStroke.fillColor = nil
                gradientStroke.strokeColor = NSColor.white.cgColor
                gradientStroke.lineWidth = stroke.lineWidth
                gradientStroke.lineCap = stroke.lineCap
                gradientStroke.lineDashPattern = stroke.dash.map { NSNumber(value: Double($0)) }
                gradientStroke.lineDashPhase = stroke.dashPhase
                gradient.mask = gradientStroke
            } else {
                gradient.mask = nil
                context.clip(to: path)
            }
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            gradient.render(in: context)
        }
    }
}

private final class HostingShadowView: NSView {
    var color = NSColor.clear
    var radius: CGFloat = 0
    var offset = CGSize.zero

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard radius.isFinite, !bounds.isEmpty, color.alpha > 0,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let steps = radius > 0 ? min(12, max(2, Int(ceil(min(radius, 12))))) : 1
        let base = bounds.offsetBy(dx: offset.width, dy: -offset.height)
        for step in (0..<steps).reversed() {
            let spread = radius * CGFloat(step) / CGFloat(steps)
            let rect = base.insetBy(dx: -spread, dy: -spread)
            let rounded = max(0, min(rect.width / 2, rect.height / 2, spread + radius / 2))
            let path = CGPath(roundedRect: rect, cornerWidth: rounded, cornerHeight: rounded, transform: nil)
            let alpha = 1 - pow(1 - color.alpha, 1 / CGFloat(steps))
            context.setFillColor(color.withAlphaComponent(alpha).cgColor)
            context.addPath(path)
            context.fillPath()
        }
    }
}

private protocol HostingMountContainer: AnyObject {
    func unmountHostedChildren()
}

private final class HostingNativeView: NSView, HostingMountContainer {
    private let instance: HostedNativeInstance
    private var configuration: HostedNativeDescription
    private var environment: EnvironmentValues
    private var live = true
    var key: HostedNativeDescription.Key { configuration.key }

    init(_ description: HostedNativeDescription, disabled: Bool) {
        configuration = description
        let environment = description.environment(disabled: disabled)
        self.environment = environment
        instance = MainActor.assumeIsolated { description.make(environment) }
        super.init(frame: .zero)
        addSubview(instance.view)
    }

    required init?(coder: NSCoder) { nil }

    func update(_ description: HostedNativeDescription, disabled: Bool) {
        configuration = description
        environment = description.environment(disabled: disabled)
        MainActor.assumeIsolated { instance.update(description.value, environment) }
        needsLayout = true
    }

    func fittingSize(proposal: ProposedViewSize) -> CGSize {
        let ideal = MainActor.assumeIsolated { instance.measure(configuration.value, proposal, environment) }
        if let ideal, ideal.width.isFinite, ideal.height.isFinite, ideal.width >= 0, ideal.height >= 0 {
            return ideal
        }
        return instance.view.fittingSize
    }

    override func layout() {
        super.layout()
        instance.view.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard environment.isEnabled, let hit = super.hitTest(point), hit !== self else { return nil }
        return hit
    }

    func unmountHostedChildren() {
        guard live else { return }
        live = false
        MainActor.assumeIsolated { instance.dismantle() }
        instance.view.removeFromSuperview()
    }
}

private final class HostingHover: NSResponder {
    var changed: (Bool) -> Void = { _ in }
    lazy var area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                   owner: self, userInfo: nil)

    override func mouseEntered(with event: NSEvent) { changed(true) }
    override func mouseExited(with event: NSEvent) { changed(false) }
}

private final class HostedMount {
    private let buttonTarget = HostingButtonTarget()
    private(set) var view: NSView?
    private var description: HostedPresentation?
    private var shapeMask: CAShapeLayer?
    private var hover: HostingHover?
    private var geometryDeliveryPending = false
    private weak var geometryWindow: NSWindow?
    private var geometryObserver: UUID?
    private var insertion: (AnyTransition, Animation)?
    private var layoutAnimation: Animation?

    var isPresent: Bool { description != nil }

    func minimumSize(horizontal: Bool, proposedWidth: CGFloat? = nil, proposedHeight: CGFloat? = nil) -> NSSize {
        guard let description else { return .zero }
        let padWidth = description.padding.left + description.padding.right
        let padHeight = description.padding.top + description.padding.bottom
        let contentWidth = (description.width ?? proposedWidth).map { max(0, $0 - padWidth) }
        let contentHeight = (description.height ?? proposedHeight).map { max(0, $0 - padHeight) }
        let intrinsic: NSSize
        switch (description.content, view) {
        case _ where description.isGeometryReader:
            intrinsic = NSSize(width: 10, height: 10)
        case (.spacer(let length), _):
            intrinsic = horizontal ? NSSize(width: length, height: 0) : NSSize(width: 0, height: length)
        case (.textField, let field as HostingTextField):
            let size = field.fittingSize(proposedWidth: contentWidth)
            intrinsic = NSSize(width: max(100, size.width + 12), height: max(24, size.height + 6))
        case (.native, let native as HostingNativeView):
            intrinsic = native.fittingSize(proposal: ProposedViewSize(width: contentWidth, height: contentHeight))
        case (_, let button as HostingButton):
            intrinsic = button.fittingSize(proposedWidth: contentWidth, proposedHeight: contentHeight)
        case (_, let text as NSTextField): intrinsic = text.fittingSize(proposedWidth: contentWidth)
        case (_, let stack as HostingStackView):
            intrinsic = stack.fittingSize(proposedWidth: contentWidth, proposedHeight: contentHeight)
        case (_, let scroll as HostingScrollView): intrinsic = scroll.fittingSize(proposedWidth: contentWidth)
        case (_, let popover as HostingPopoverAnchor):
            intrinsic = popover.fittingSize(proposedWidth: contentWidth, proposedHeight: contentHeight)
        case (_, let effect as HostingEffectView):
            intrinsic = effect.fittingSize(proposedWidth: contentWidth, proposedHeight: contentHeight)
        case (_, let overlay as HostingOverlayView):
            intrinsic = overlay.fittingSize(proposedWidth: contentWidth, proposedHeight: contentHeight)
        default: intrinsic = view?.fittingSize ?? .zero
        }
        let width = description.width ?? intrinsic.width + padWidth
        let height = description.height ?? intrinsic.height + padHeight
        return NSSize(width: max(description.minWidth ?? 0, min(description.maxWidth ?? .infinity, width)),
                      height: max(description.minHeight ?? 0, min(description.maxHeight ?? .infinity, height)))
    }

    func expands(horizontal: Bool) -> Bool {
        guard let description, (horizontal ? description.width : description.height) == nil else { return false }
        let maximum = horizontal ? description.maxWidth : description.maxHeight
        if description.isGeometryReader { return true }
        if maximum == .infinity { return true }
        if case .spacer = description.content { return true }
        if case .shape = description.content { return true }
        if case .image(let image) = description.content, image.stretches { return true }
        if case .divider = description.content { return horizontal }
        if let button = view as? HostingButton { return button.expands(horizontal: horizontal) }
        if let progress = view as? HostingProgressView { return horizontal && progress.fillsWidth }
        if let popover = view as? HostingPopoverAnchor { return popover.expands(horizontal: horizontal) }
        if let effect = view as? HostingEffectView { return effect.expands(horizontal: horizontal) }
        if let overlay = view as? HostingOverlayView { return overlay.expands(horizontal: horizontal) }
        return (view as? HostingStackView)?.expands(horizontal: horizontal) == true
    }

    /// Whether the mounted NSView itself fills its allocated frame rather than being
    /// aligned at its intrinsic size inside a larger `.frame(...)` box.
    private func contentExpands(horizontal: Bool) -> Bool {
        guard let description else { return false }
        if description.isGeometryReader { return true }
        switch description.content {
        case .spacer, .shape, .shadow, .scroll, .native, .textField, .button, .picker, .menu:
            return true
        case .divider:
            return horizontal
        case .image(let image):
            return image.stretches
        default:
            break
        }
        if let progress = view as? HostingProgressView { return horizontal && progress.fillsWidth }
        if let popover = view as? HostingPopoverAnchor { return popover.expands(horizontal: horizontal) }
        if let effect = view as? HostingEffectView { return effect.expands(horizontal: horizontal) }
        if let overlay = view as? HostingOverlayView { return overlay.expands(horizontal: horizontal) }
        return (view as? HostingStackView)?.expands(horizontal: horizontal) == true
    }

    private func preservesFullFrame(for view: NSView) -> Bool {
        guard let description else { return false }
        let interactive = description.hitShape != nil || description.hostedTap != nil ||
            description.hostedDrag != nil || description.hover != nil || !description.contextMenuRows.isEmpty
        if let stack = view as? HostingStackView {
            return stack.matchesOverlayAlignment(description.alignment) || interactive
        }
        return interactive
    }

    private func intrinsicSize(of view: NSView, proposedWidth: CGFloat, proposedHeight: CGFloat) -> NSSize {
        if let native = view as? HostingNativeView {
            return native.fittingSize(proposal: ProposedViewSize(width: proposedWidth, height: proposedHeight))
        }
        if let text = view as? NSTextField, !(text is HostingTextField) {
            return text.fittingSize(proposedWidth: proposedWidth)
        }
        if let stack = view as? HostingStackView {
            return stack.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        }
        if let overlay = view as? HostingOverlayView {
            return overlay.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        }
        if let effect = view as? HostingEffectView {
            return effect.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        }
        if let popover = view as? HostingPopoverAnchor {
            return popover.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        }
        if let button = view as? HostingButton {
            return button.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        }
        return view.fittingSize
    }

    var canReduceWidthForFit: Bool {
        guard description?.width == nil else { return false }
        return (view as? HostingStackView)?.canReduceWidthForFit == true
    }

    func baselineOffset(for height: CGFloat) -> CGFloat {
        let font = (view as? NSTextField)?.font ?? (view as? NSButton)?.font
        return max(0, height / 2 - (font?.pointSize ?? 13) * 0.35)
    }

    func view(withID id: AnyHashable) -> NSView? {
        if description?.id == id { return view }
        if let effect = view as? HostingEffectView { return effect.view(withID: id) }
        if let overlay = view as? HostingOverlayView { return overlay.view(withID: id) }
        return (view as? HostingStackView)?.view(withID: id)
    }

    func place(in rect: NSRect) {
        guard let description else { return }
        let inset = description.padding
        var frame = NSRect(x: rect.minX + inset.left, y: rect.minY + inset.bottom,
                           width: max(0, min(description.maxWidth ?? .infinity, rect.width) - inset.left - inset.right),
                           height: max(0, min(description.maxHeight ?? .infinity, rect.height) - inset.top - inset.bottom))
        if let stack = view as? HostingStackView {
            stack.frameAlignment = description.alignment
        }
        if let view, !preservesFullFrame(for: view) {
            let shrinksHorizontal = !contentExpands(horizontal: true)
            let shrinksVertical = !contentExpands(horizontal: false)
            if shrinksHorizontal || shrinksVertical {
                let size = intrinsicSize(of: view, proposedWidth: frame.width, proposedHeight: frame.height)
                if shrinksHorizontal {
                    let width = min(frame.width, size.width)
                    switch description.alignment {
                    case .leading, .topLeading, .bottomLeading: break
                    case .trailing, .bottomTrailing, .topTrailing: frame.origin.x += frame.width - width
                    case .center, .top, .bottom: frame.origin.x += (frame.width - width) / 2
                    }
                    frame.size.width = width
                }
                if shrinksVertical {
                    let height = min(frame.height, size.height)
                    let remaining = frame.height - height
                    switch description.alignment {
                    case .bottom, .bottomLeading, .bottomTrailing: break
                    case .top, .topLeading, .topTrailing: frame.origin.y += remaining
                    case .center, .leading, .trailing: frame.origin.y += remaining / 2
                    }
                    frame.size.height = height
                }
            }
        }
        let unscaled = frame.size
        let scale = description.scale.isFinite ? max(0, description.scale) : 1
        frame = frame.insetBy(dx: frame.width * (1 - scale) / 2, dy: frame.height * (1 - scale) / 2)
        frame.origin.x += description.offset.x
        frame.origin.y -= description.offset.y
        if let view {
            let animation = layoutAnimation
            layoutAnimation = nil
            if let animation, animation.canPlay(in: view), view.frame != frame {
                animation.animateView(view) { $0.frame = frame }
            } else { view.frame = frame }
            if view.bounds.size != unscaled { view.bounds.size = unscaled }
            observeGeometry(in: description.geometryChanged != nil ? view.window : nil)
            if geometryWindow != nil { scheduleGeometry() }
            if let (effect, animation) = insertion, unscaled.width > 0, unscaled.height > 0 {
                insertion = nil
                MainActor.assumeIsolated { effect.apply(to: view, animation: animation, inserting: true) }
            }
        }
        applyClip()
        (view as? HostingTextField)?.scheduleFocusUpdate()
    }

    private func observeGeometry(in window: NSWindow?) {
        guard window !== geometryWindow else { return }
        MainActor.assumeIsolated {
            if let geometryObserver { geometryWindow?.removePlatformPresentationObserver(geometryObserver) }
            geometryWindow = window
            geometryObserver = window?.addPlatformPresentationObserver { [weak self] in self?.scheduleGeometry() }
        }
    }

    private func scheduleGeometry() {
        guard !geometryDeliveryPending else { return }
        geometryDeliveryPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.geometryDeliveryPending = false
            guard let view = self.view, view.window != nil else { return }
            self.description?.geometryChanged?(view)
        }
    }

    func render(_ description: HostedPresentation?, in parent: NSView, disabled: Bool = false,
                removalAnimation: Animation? = nil) {
        let animation = description?.animationTransaction?.animation
        if self.description?.structuralPath != description?.structuralPath ||
            self.description?.id != description?.id {
            unmount(removingWith: description == nil ? removalAnimation : animation)
        }
        let previousView = view
        self.description = description
        let isDisabled = disabled || description?.disabled == true
        buttonTarget.invoke = nil
        switch description?.content {
        case .progress(let progress):
            let view = self.view as? HostingProgressView ?? HostingProgressView()
            view.update(progress, size: description?.controlSize ?? .regular)
            mount(view, in: parent)
        case .image(let image):
            let view = self.view as? HostingImageView ?? HostingImageView()
            view.image = image.image
            view.tiles = image.tiles
            view.contentTintColor = image.imageForegroundColor ?? (image.foreground == .secondary ? .secondaryLabelColor : nil)
            switch image.aspectMode {
            case .fit: view.imageScaling = .scaleProportionallyUpOrDown
            case .fill: view.imageScaling = .scaleProportionallyToFill
            case nil: view.imageScaling = image.stretches ? .scaleAxesIndependently : .scaleProportionallyDown
            }
            switch image.sampling {
            case .none: view.interpolation = .none
            case .low: view.interpolation = .low
            case .medium: view.interpolation = .medium
            case .high: view.interpolation = .high
            }
            mount(view, in: parent)
        case .text(let text):
            let view = self.view.flatMap { $0 is HostingTextField ? nil : $0 as? NSTextField } ?? NSTextField(labelWithString: "")
            if let attributed = text.nativeAttributedLabel() {
                if !view.attributedStringValue.isEqual(to: attributed) { view.attributedStringValue = attributed }
            } else {
                view.stringValue = text.string
            }
            view.font = text.nativeLabelFont()
            view.textColor = text.textForegroundColor ?? (text.foreground == .secondary ? .secondaryLabelColor : nil)
            view.wraps = text.wraps
            view.hostedParagraph = text.paragraph.map { ($0.lineLimit, $0.lineSpacing) }
            view.alignment = text.alignment
            let lineBreak = text.truncation?.native ?? (text.paragraph?.lineLimit == 1 ? .byTruncatingTail : .byClipping)
            if view.lineBreakMode != lineBreak { view.lineBreakMode = lineBreak }
            if view.isBordered { view.isBordered = false }
            view.usesSelectionEditorOnFocus = text.selectable
            view.isSelectable = text.selectable && !isDisabled
            mount(view, in: parent)
        case .textField(let field, let value):
            let view = self.view as? HostingTextField ?? HostingTextField(frame: .zero)
            view.text = field.text
            view.focus = description?.focus
            view.submit = description?.submit
            view.isBordered = field.bordered
            view.font = field.nativeFont
            view.textColor = field.foregroundColor
            if view.isEditable == isDisabled { view.isEditable = !isDisabled }
            view.stringValue = value
            if let prompt = field.prompt, let color = prompt.textForegroundColor {
                let attributed = NSAttributedString(string: prompt.string, attributes: [.foregroundColor: color])
                if view.placeholderAttributedString?.isEqual(to: attributed) != true {
                    view.placeholderAttributedString = attributed
                }
            } else {
                if view.placeholderAttributedString != nil { view.placeholderAttributedString = nil }
                let prompt = field.prompt?.string ?? field.title
                if view.placeholderString != prompt { view.placeholderString = prompt }
            }
            mount(view, in: parent)
            view.scheduleFocusUpdate()
        case .native(let description):
            let current = view as? HostingNativeView
            let native: HostingNativeView
            if let current, current.key == description.key {
                native = current
            } else {
                unmount()
                native = HostingNativeView(description, disabled: isDisabled)
            }
            native.update(description, disabled: isDisabled)
            mount(native, in: parent)
        case .popover(let base, let request):
            let view = self.view as? HostingPopoverAnchor ?? HostingPopoverAnchor()
            mount(view, in: parent)
            MainActor.assumeIsolated { view.render(base, request: request, disabled: isDisabled) }
        case .picker(let picker):
            mountDropdown(.text(Text(picker.label)), rows: picker.rows, in: parent, disabled: isDisabled)
        case .menu(let menu):
            mountDropdown(menu.buttonLabel, rows: menu.rows, in: parent, disabled: isDisabled)
        case .divider:
            mount(view as? HostingDivider ?? HostingDivider(), in: parent)
        case .overlay(let base, let accessory, let alignment):
            renderLayered(base, accessory: accessory, behind: false, alignment: alignment, parent: parent,
                          disabled: isDisabled, animation: animation)
        case .background(let base, let accessory):
            renderLayered(base, accessory: accessory, behind: true, alignment: .center, parent: parent,
                          disabled: isDisabled, animation: animation)
        case .mask(let base, let accessory, let alignment):
            renderLayered(base, accessory: accessory, behind: false, alignment: alignment, parent: parent,
                          disabled: isDisabled, animation: animation, masking: true)
        case .effect(let content, let effect):
            let view = self.view as? HostingEffectView ?? HostingEffectView()
            mount(view, in: parent)
            view.render(content, effect: effect, disabled: isDisabled)
        case .shape(let shape):
            let view = self.view as? HostingShapeView ?? HostingShapeView()
            MainActor.assumeIsolated { view.update(shape, animation: animation) }
            mount(view, in: parent)
        case .shadow(let color, let radius, let offset):
            let view = self.view as? HostingShadowView ?? HostingShadowView()
            view.color = color
            view.radius = radius
            view.offset = offset
            view.needsDisplay = true
            mount(view, in: parent)
        case .scroll(let content, let coordinator, let indicators, let axes):
            let view = self.view as? HostingScrollView ?? HostingScrollView(frame: .zero)
            mount(view, in: parent)
            view.axes = axes
            let shows = indicators != .hidden && indicators != .never
            view.hasVerticalScroller = axes == .vertical && shows
            view.hasHorizontalScroller = axes == .horizontal && shows
            view.autohidesScrollers = indicators != .visible
            view.render(content, disabled: isDisabled)
            coordinator?.target = view
        case .section(let title, let child):
            let header = HostedChild(position: .ordinal(0), description: HostedPresentation(content: .text(Text(title))))
            let content = HostedChild(position: .ordinal(1), description: child)
            renderStack(.vertical(.leading, 8), children: [header, content], parent: parent, disabled: isDisabled, animation: animation)
        case .button(let label, let checked, let action):
            let view = configureButton(label, checked: checked, disabled: isDisabled)
            buttonTarget.invoke = action
            mount(view, in: parent)
        case .stack(let stack, let children):
            renderStack(stack, children: children, parent: parent, disabled: isDisabled, animation: animation)
        case .list(let children), .group(let children):
            renderStack(.vertical(.center, 8), children: children, parent: parent, disabled: isDisabled, animation: animation)
        case .spacer, nil:
            mount(nil, in: parent)
        }
        if let description {
            for space in description.coordinateSpaces { space.view = view }
        }
        view?.participatesInHitTesting = description?.allowsHitTesting != false
        if let view, let shape = description?.hitShape {
            view.hitTestRegion = { [weak view] point in
                guard let view else { return false }
                let bounds = view.bounds
                let local = view.isFlipped ? point : CGPoint(x: point.x, y: bounds.minY + bounds.maxY - point.y)
                return MainActor.assumeIsolated { shape(bounds).native.contains(local) }
            }
        } else {
            view?.hitTestRegion = nil
        }
        if let view, let changed = description?.hover {
            if hover == nil {
                let tracking = HostingHover()
                hover = tracking
                view.addTrackingArea(tracking.area)
            }
            hover?.changed = changed
        } else if let hover {
            view?.removeTrackingArea(hover.area)
            self.hover = nil
        }
        view?.toolTip = description?.help
        if let rows = description?.contextMenuRows, !rows.isEmpty, !isDisabled {
            view?.hostedContextMenu = { MainActor.assumeIsolated { makeHostedMenu(rows) } }
        } else {
            view?.hostedContextMenu = nil
        }
        MainActor.assumeIsolated {
            view?.setAccessibilityLabel(description?.label)
            view?.setAccessibilityValue(description?.accessibilityValue)
            view?.setAccessibilitySelected(description?.accessibilityTraits.contains(.isSelected) == true)
            switch description?.content {
            case .picker, .menu: view?.setAccessibilityRole(.popUpButton)
            case _ where description?.accessibilityTraits.contains(.isButton) == true: view?.setAccessibilityRole(.button)
            case _ where description?.accessibilityChildren == .combine: view?.setAccessibilityRole(.group)
            default: view?.setAccessibilityRole(nil)
            }
        }
        view?.accessibilityHiddenFromTree = description?.accessibilityHidden == true
        view?.combinesAccessibilityChildren = description?.accessibilityChildren == .combine
        if let activate = description?.accessibilityAction, !isDisabled {
            view?.accessibilityActivation = { MainActor.assumeIsolated { activate() } }
        } else {
            view?.accessibilityActivation = nil
        }
        view?.hostedDrag = isDisabled ? nil : description?.hostedDrag
        if let tap = description?.hostedTap, !isDisabled {
            view?.hostedTap = { count in MainActor.assumeIsolated { tap(count) } }
        } else {
            view?.hostedTap = nil
        }
        if let view {
            let opacity = description?.opacity ?? 1
            if let animation, animation.canPlay(in: view) {
                if previousView === view {
                    layoutAnimation = animation
                    animation.animateView(view) { $0.alphaValue = opacity }
                } else {
                    insertion = (description?.transition ?? .opacity, animation)
                    view.alphaValue = opacity
                }
            } else { view.alphaValue = opacity }
        }
    }

    private func mountDropdown(_ label: HostedButtonLabel, rows: [HostedMenuRow], in parent: NSView, disabled: Bool) {
        let view = configureButton(label, checked: nil, disabled: disabled || !rows.contains(where: \.isSelectable))
        buttonTarget.invoke = { [weak view] in
            guard let view else { return }
            MainActor.assumeIsolated {
                let menu = makeHostedMenu(rows)
                _ = menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: view.bounds.minY), in: view)
            }
        }
        mount(view, in: parent)
    }

    private func configureButton(_ label: HostedButtonLabel, checked: Bool?, disabled: Bool) -> HostingButton {
        let view = self.view as? HostingButton ?? HostingButton()
        switch label {
        case .text(let text):
            view.setLabel(nil, disabled: disabled)
            view.title = text.string
            view.image = nil
            view.imagePosition = .noImage
            view.font = text.nativeLabelFont()
            view.contentTintColor = text.textForegroundColor ?? (text.foreground == .secondary ? .secondaryLabelColor : nil)
        case .image(let image):
            view.setLabel(nil, disabled: disabled)
            view.title = description?.label ?? image.image?.accessibilityDescription ?? ""
            view.image = image.image
            view.imagePosition = .imageOnly
            view.font = nil
            view.contentTintColor = image.imageForegroundColor ?? (image.foreground == .secondary ? .secondaryLabelColor : nil)
        case .content(let label):
            view.setLabel(label, disabled: disabled)
            view.title = description?.label ?? ""
            view.image = nil
            view.imagePosition = .noImage
        }
        view.controlSize = description?.controlSize ?? .regular
        view.isBordered = description?.borderless != true
        if case .content = label { view.showsTitle = false }
        else { view.showsTitle = description?.hidesButtonTitle != true }
        view.isEnabled = !disabled
        view.setButtonType(checked == nil ? .momentaryPushIn : .switch)
        view.state = checked == true ? .on : .off
        view.shortcut = description?.shortcut
        view.target = buttonTarget
        view.action = Selector(HostingButtonTarget.self) { $0.invoke?() }
        return view
    }

    private func applyClip() {
        guard let view else { return }
        guard let path = description?.clipPath else {
            if let shapeMask, view.layer?.mask === shapeMask { view.layer?.mask = nil }
            shapeMask = nil
            return
        }
        let mask = shapeMask ?? CAShapeLayer()
        if shapeMask == nil { mask.fillColor = NSColor.labelColor.cgColor }
        let nativePath = MainActor.assumeIsolated { path(view.bounds).native }
        if view.isFlipped {
            mask.path = nativePath
        } else {
            var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: view.bounds.minY + view.bounds.maxY)
            mask.path = nativePath.copy(using: &flip)
        }
        if shapeMask == nil {
            view.wantsLayer = true
            view.layer?.mask = mask
            shapeMask = mask
        }
    }

    private func renderLayered(_ content: HostedPresentation?, accessory: HostedPresentation?, behind: Bool, alignment: Alignment,
                               parent: NSView, disabled: Bool, animation: Animation?, masking: Bool = false) {
        let view = self.view as? HostingOverlayView ?? HostingOverlayView()
        mount(view, in: parent)
        view.render(content, accessory: accessory, behind: behind, alignment: alignment, disabled: disabled,
                    animation: animation, masking: masking)
    }

    private func renderStack(_ stack: HostedStack, children: [HostedChild], parent: NSView, disabled: Bool, animation: Animation?) {
        let view = self.view as? HostingStackView ?? HostingStackView()
        mount(view, in: parent)
        view.render(stack, children: children, disabled: disabled, animation: animation)
    }

    func unmount(removingWith animation: Animation? = nil) {
        observeGeometry(in: nil)
        insertion = nil
        layoutAnimation = nil
        let previous = view
        if let hover { previous?.removeTrackingArea(hover.area) }
        hover = nil
        view = nil
        shapeMask = nil
        guard let previous else { return }
        if let animation, animation.canPlay(in: previous) {
            let effect = description?.transition ?? .opacity
            previous.participatesInHitTesting = false
            previous.accessibilityHiddenFromTree = true
            MainActor.assumeIsolated { effect.apply(to: previous, animation: animation, inserting: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + animation.delayTime + animation.duration) { [weak previous] in
                (previous as? HostingMountContainer)?.unmountHostedChildren()
                previous?.removeFromSuperview()
            }
        } else {
            (previous as? HostingMountContainer)?.unmountHostedChildren()
            previous.removeFromSuperview()
        }
    }

    private func mount(_ view: NSView?, in parent: NSView) {
        guard self.view !== view else { return }
        unmount()
        self.view = view
        if let view { parent.addSubview(view) }
    }
}

private final class HostingPopoverAnchor: NSView, HostingMountContainer {
    private let base = HostedMount()
    private let coordinator = MainActor.assumeIsolated { HostingPopover() }

    @MainActor func render(_ content: HostedPresentation?, request: HostedPopoverRequest, disabled: Bool) {
        base.render(content, in: self, disabled: disabled)
        coordinator.anchor = self
        coordinator.request = request
        coordinator.update()
        needsLayout = true
    }

    func unmountHostedChildren() {
        base.unmount()
        MainActor.assumeIsolated {
            coordinator.request = nil
            coordinator.update()
        }
    }

    @MainActor override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        coordinator.update()
    }

    override var fittingSize: NSSize { fittingSize(proposedWidth: nil, proposedHeight: nil) }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat?) -> NSSize {
        base.minimumSize(horizontal: true, proposedWidth: proposedWidth, proposedHeight: proposedHeight)
    }

    func expands(horizontal: Bool) -> Bool { base.expands(horizontal: horizontal) }

    override func layout() {
        super.layout()
        base.place(in: bounds)
    }
}

private final class HostingOverlayView: NSView, HostingMountContainer {
    private let base = HostedMount()
    private let overlay = HostedMount()
    private var drawsBehind = false
    private var alignment = Alignment.center

    func render(_ content: HostedPresentation?, accessory: HostedPresentation?, behind: Bool, alignment: Alignment,
                disabled: Bool, animation: Animation?, masking: Bool) {
        drawsBehind = behind
        self.alignment = alignment
        if masking != (hostedOpacityMask != nil) {
            overlay.unmount()
            hostedOpacityMask = masking ? NSView(frame: .zero) : nil
        }
        base.render(content, in: self, disabled: disabled)
        overlay.render(accessory, in: hostedOpacityMask ?? self, disabled: disabled, removalAnimation: animation)
        hostedBackgroundDragView = behind ? overlay.view : nil
        if !masking {
            let front = behind ? base.view : overlay.view
            if let front, subviews.last !== front { addSubview(front) }
        }
        needsLayout = true
    }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat? = nil) -> NSSize {
        base.minimumSize(horizontal: false, proposedWidth: proposedWidth, proposedHeight: proposedHeight)
    }

    func unmountHostedChildren() {
        base.unmount()
        overlay.unmount()
    }

    func expands(horizontal: Bool) -> Bool { base.expands(horizontal: horizontal) }

    func view(withID id: AnyHashable) -> NSView? {
        (hostedOpacityMask == nil ? overlay.view(withID: id) : nil) ?? base.view(withID: id)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard participatesInHitTesting, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        let inside = bounds.contains(local) && hitTestRegion?(local) != false
        if !inside && (clipsToBounds || layer?.mask != nil || hostedOpacityMask != nil) { return nil }
        for child in subviews.reversed() where !child.isHidden {
            if let hit = child.hitTest(local) { return hit }
        }
        return inside ? self : nil
    }

    override func layout() {
        super.layout()
        base.place(in: bounds)
        if let mask = hostedOpacityMask {
            mask.frame = bounds
            mask.bounds = bounds
        }
        if drawsBehind {
            overlay.place(in: bounds)
            return
        }
        let ideal = overlay.minimumSize(horizontal: false, proposedWidth: bounds.width)
        let width = overlay.expands(horizontal: true) ? bounds.width : min(bounds.width, ideal.width)
        let height = overlay.expands(horizontal: false) ? bounds.height : min(bounds.height, ideal.height)
        let x: CGFloat
        let y: CGFloat
        switch alignment {
        case .leading, .topLeading, .bottomLeading: x = bounds.minX
        case .trailing, .bottomTrailing, .topTrailing: x = bounds.maxX - width
        default: x = bounds.midX - width / 2
        }
        switch alignment {
        case .bottom, .bottomLeading, .bottomTrailing: y = bounds.minY
        case .top, .topLeading, .topTrailing: y = bounds.maxY - height
        default: y = bounds.midY - height / 2
        }
        overlay.place(in: NSRect(x: x, y: y, width: width, height: height))
    }
}

private final class HostingEffectView: NSView, HostingMountContainer {
    private let content = HostedMount()
    private let surface = NSView()
    private var effect: HostedViewEffect = .position(.zero)

    func render(_ description: HostedPresentation, effect: HostedViewEffect, disabled: Bool) {
        self.effect = effect
        if surface.superview == nil { addSubview(surface) }
        if case .blur(let radius, let opaque) = effect { surface.setHostedBlur(radius: radius, opaque: opaque) }
        else { surface.setHostedBlur(radius: 0, opaque: false) }
        if case .clip(let antialiased) = effect {
            surface.clipsToBounds = !antialiased
            if antialiased && surface.hostedOpacityMask == nil {
                let mask = NSView()
                mask.wantsLayer = true
                mask.layer?.backgroundColor = NSColor.white.cgColor
                surface.hostedOpacityMask = mask
            } else if !antialiased { surface.hostedOpacityMask = nil }
        } else {
            surface.clipsToBounds = false
            surface.hostedOpacityMask = nil
        }
        if case .rotation(let angle, let anchor) = effect {
            surface.setHostedRotation(angle.radians, anchor: CGPoint(x: anchor.x, y: anchor.y))
        } else {
            surface.setHostedRotation(0, anchor: CGPoint(x: 0.5, y: 0.5))
        }
        content.render(description, in: surface, disabled: disabled)
        needsLayout = true
    }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat?) -> NSSize {
        let ideal = content.minimumSize(horizontal: false, proposedWidth: proposedWidth, proposedHeight: proposedHeight)
        guard case .position = effect else { return ideal }
        return NSSize(width: proposedWidth ?? ideal.width, height: proposedHeight ?? ideal.height)
    }

    func expands(horizontal: Bool) -> Bool {
        if case .position = effect { return true }
        return content.expands(horizontal: horizontal)
    }

    func view(withID id: AnyHashable) -> NSView? { content.view(withID: id) }

    func unmountHostedChildren() { content.unmount() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard participatesInHitTesting, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        if case .rotation = effect {
            guard hitTestRegion?(local) != false else { return nil }
            return surface.hitTest(local)
        }
        if case .clip = effect { return super.hitTest(point) }
        let inside = bounds.contains(local) && hitTestRegion?(local) != false
        if let hit = surface.hitTest(local) { return hit }
        return inside ? self : nil
    }

    override func layout() {
        super.layout()
        let ideal = content.minimumSize(horizontal: false, proposedWidth: bounds.width, proposedHeight: bounds.height)
        let size = NSSize(width: content.expands(horizontal: true) ? bounds.width : ideal.width,
                          height: content.expands(horizontal: false) ? bounds.height : ideal.height)
        let center: CGPoint
        if case .position(let point) = effect {
            center = CGPoint(x: point.x.isFinite ? bounds.minX + point.x : bounds.midX,
                             y: point.y.isFinite ? bounds.maxY - point.y : bounds.midY)
        } else {
            center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        surface.frame = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                               width: size.width, height: size.height)
        if let mask = surface.hostedOpacityMask { mask.frame = surface.bounds }
        content.place(in: surface.bounds)
    }
}

private final class HostingScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class HostingScrollView: NSScrollView, HostedScrollTarget, HostingMountContainer {
    private let document = HostingScrollDocument(frame: .zero)
    private let mounted = HostedMount()
    private var requestedTarget: (id: AnyHashable, anchor: UnitPoint?, animation: Animation?)?
    private var scrollAnimation: WindowAnimation?
    private var expectedScrollOrigin: NSPoint?
    var axes: Axis.Set = .vertical

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        documentView = document
    }

    required init?(coder: NSCoder) { return nil }

    func render(_ content: HostedPresentation?, disabled: Bool) {
        mounted.render(content, in: document, disabled: disabled)
        needsLayout = true
    }

    func unmountHostedChildren() { mounted.unmount() }

    func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        if axes == .horizontal {
            let ideal = mounted.minimumSize(horizontal: true)
            return NSSize(width: min(proposedWidth ?? ideal.width, ideal.width), height: ideal.height)
        }
        let size = mounted.minimumSize(horizontal: false, proposedWidth: proposedWidth)
        return NSSize(width: size.width, height: min(size.height, 96))
    }

    override func layout() {
        let size: NSSize
        if axes == .horizontal {
            let width = mounted.minimumSize(horizontal: true).width
            size = NSSize(width: max(width, bounds.width), height: bounds.height)
        } else {
            let height = mounted.minimumSize(horizontal: false, proposedWidth: bounds.width).height
            size = NSSize(width: bounds.width, height: max(height, bounds.height))
        }
        if document.frame.size != size { document.frame.size = size }
        mounted.place(in: NSRect(origin: .zero, size: size))
        document.layoutSubtreeIfNeeded()
        super.layout()
        revealRequestedTarget()
    }

    @MainActor func scroll(to id: AnyHashable, anchor: UnitPoint?) {
        requestedTarget = (id, anchor, HostedAnimationTransaction.current?.animation)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func revealRequestedTarget() {
        guard let requestedTarget else { return }
        self.requestedTarget = nil
        guard let view = mounted.view(withID: requestedTarget.id) else { return }
        let target = view.convert(view.bounds, to: document)
        let visible = documentVisibleRect
        var origin = contentView.bounds.origin
        if axes == .horizontal {
            if let anchor = requestedTarget.anchor {
                origin.x = target.minX - (visible.width - target.width) * anchor.x
            } else if target.minX < visible.minX {
                origin.x = target.minX
            } else if target.maxX > visible.maxX {
                origin.x = target.maxX - visible.width
            }
        } else if let anchor = requestedTarget.anchor {
            let fromTop = 1 - anchor.verticalFraction
            origin.y = target.minY - (visible.height - target.height) * fromTop
        } else if target.minY < visible.minY {
            origin.y = target.minY
        } else if target.maxY > visible.maxY {
            origin.y = target.maxY - visible.height
        }
        let start = contentView.bounds.origin
        let targetOrigin = contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin
        scrollAnimation = nil
        expectedScrollOrigin = nil
        guard start != targetOrigin, let animation = requestedTarget.animation, animation.canPlay(in: self) else {
            contentView.scroll(to: targetOrigin)
            return
        }
        expectedScrollOrigin = start
        MainActor.assumeIsolated {
            scrollAnimation = WindowAnimation(duration: animation.duration, timing: animation.timing, delay: animation.delayTime) {
                [weak self] progress, finished in
                guard let self else { return }
                guard self.contentView.bounds.origin == self.expectedScrollOrigin else {
                    self.scrollAnimation = nil
                    self.expectedScrollOrigin = nil
                    return
                }
                let finish = finished || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                let point = finish ? targetOrigin : CGPoint(x: start.x + (targetOrigin.x - start.x) * progress,
                                                            y: start.y + (targetOrigin.y - start.y) * progress)
                self.contentView.scroll(to: point)
                self.expectedScrollOrigin = finish ? nil : self.contentView.bounds.origin
                if finish { self.scrollAnimation = nil }
            }
        }
    }
}

private final class HostingStackView: NSView, HostingMountContainer {
    private var stack = HostedStack.vertical(.center, 8)
    private var children: [HostedMount] = []
    private var mounts: [HostedPosition: HostedMount] = [:]
    var frameAlignment = Alignment.center

    func matchesOverlayAlignment(_ alignment: Alignment) -> Bool {
        if case .overlaid(let stackAlignment) = stack { return stackAlignment == alignment }
        return false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard participatesInHitTesting, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        let inside = bounds.contains(local) && hitTestRegion?(local) != false
        if !inside && (clipsToBounds || layer?.mask != nil || hostedOpacityMask != nil) { return nil }
        for child in subviews.reversed() where !child.isHidden {
            if let hit = child.hitTest(local) { return hit }
        }
        return inside ? self : nil
    }

    func render(_ stack: HostedStack, children descriptions: [HostedChild], disabled: Bool, animation: Animation?) {
        self.stack = stack
        var next: [HostedPosition: HostedMount] = [:]
        children = descriptions.map { child in
            let mount = mounts.removeValue(forKey: child.position) ?? HostedMount()
            mount.render(child.description, in: self, disabled: disabled)
            next[child.position] = mount
            return mount
        }
        for obsolete in mounts.values { obsolete.render(nil, in: self, removalAnimation: animation) }
        mounts = next
        let arranged = children.compactMap(\.view)
        if !zip(arranged, subviews).allSatisfy({ $0 === $1 }) {
            for view in arranged { addSubview(view) }
        }
        needsLayout = true
    }

    func view(withID id: AnyHashable) -> NSView? {
        for child in children {
            if let view = child.view(withID: id) { return view }
        }
        return nil
    }

    func expands(horizontal: Bool) -> Bool {
        if case .grid(let grid) = stack { return horizontal && grid.flexible }
        return children.contains { child in
            // A spacer only expands along the axis of its own stack.
            (horizontal == stack.horizontal || child.view != nil) && child.expands(horizontal: horizontal)
        }
    }

    private var visibleChildren: [HostedMount] { children.filter(\.isPresent) }

    var canReduceWidthForFit: Bool {
        if case .fits(let axes) = stack { return axes.contains(.horizontal) }
        if case .vertical = stack { return visibleChildren.contains { $0.canReduceWidthForFit } }
        return false
    }

    private func fittedChild(_ children: [HostedMount], axes: Axis.Set, width: CGFloat?, height: CGFloat?) -> HostedMount? {
        children.first { child in
            let natural = child.minimumSize(horizontal: false)
            let fitsWidth = !axes.contains(.horizontal) || width.map { natural.width <= $0 } != false
            let fitsHeight = !axes.contains(.vertical) || height.map { natural.height <= $0 } != false
            return fitsWidth && fitsHeight
        } ?? children.last
    }

    func unmountHostedChildren() {
        for child in children { child.unmount() }
        children.removeAll()
        mounts.removeAll()
    }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat? = nil) -> NSSize {
        let visible = visibleChildren
        if case .grid(let grid) = stack { return gridLayout(grid, children: visible, width: proposedWidth).size }
        if case .fits(let axes) = stack {
            return fittedChild(visible, axes: axes, width: proposedWidth, height: proposedHeight)?
                .minimumSize(horizontal: false, proposedWidth: proposedWidth, proposedHeight: proposedHeight) ?? .zero
        }
        let sizes = visible.map { $0.minimumSize(horizontal: stack.horizontal,
                                                 proposedWidth: stack.horizontal ? nil : proposedWidth,
                                                 proposedHeight: stack.horizontal ? proposedHeight : nil) }
        if case .overlaid = stack {
            return NSSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
        }
        let gaps = CGFloat(max(0, visible.count - 1)) * stack.spacing
        if stack.horizontal {
            return NSSize(width: sizes.reduce(gaps) { $0 + $1.width },
                          height: sizes.map(\.height).max() ?? 0)
        }
        return NSSize(width: sizes.map(\.width).max() ?? 0,
                      height: sizes.reduce(gaps) { $0 + $1.height })
    }

    override func layout() {
        super.layout()
        let visible = visibleChildren
        if case .grid(let grid) = stack {
            layoutGrid(grid, children: visible)
            return
        }
        if case .fits(let axes) = stack {
            let selected = fittedChild(visible, axes: axes, width: bounds.width, height: bounds.height)
            for child in visible {
                child.view?.isHidden = child !== selected
                if child === selected { child.place(in: bounds) }
            }
            return
        }
        if case .overlaid(let alignment) = stack {
            for child in visible {
                let ideal = child.minimumSize(horizontal: false, proposedWidth: bounds.width, proposedHeight: bounds.height)
                let width = child.expands(horizontal: true) ? bounds.width : ideal.width
                let height = child.expands(horizontal: false) ? bounds.height : ideal.height
                let x: CGFloat
                switch alignment {
                case .leading, .topLeading, .bottomLeading: x = bounds.minX
                case .trailing, .bottomTrailing, .topTrailing: x = bounds.maxX - width
                default: x = bounds.midX - width / 2
                }
                let y: CGFloat
                switch alignment {
                case .bottom, .bottomLeading, .bottomTrailing: y = bounds.minY
                case .top, .topLeading, .topTrailing: y = bounds.maxY - height
                case .center, .leading, .trailing: y = bounds.midY - height / 2
                }
                child.place(in: NSRect(x: x, y: y, width: width, height: height))
            }
            return
        }
        let horizontal = stack.horizontal
        let flexibleCount = visible.count { $0.expands(horizontal: horizontal) }
        let ideal = fittingSize(proposedWidth: bounds.width, proposedHeight: bounds.height)
        let extra = horizontal ? bounds.width - ideal.width : bounds.height - ideal.height
        let flexLength = flexibleCount > 0 ? max(0, extra) / CGFloat(flexibleCount) : 0
        let fitsCount = horizontal ? visible.count { $0.canReduceWidthForFit } : 0
        let widthReduction = fitsCount > 0 ? max(0, -extra) / CGFloat(fitsCount) : 0
        var cursor = horizontal ? bounds.minX : bounds.maxY
        if flexibleCount == 0 && extra > 0 {
            if horizontal {
                switch frameAlignment {
                case .leading, .topLeading, .bottomLeading: break
                case .trailing, .topTrailing, .bottomTrailing: cursor += extra
                case .center, .top, .bottom: cursor += extra / 2
                }
            } else {
                switch frameAlignment {
                case .top, .topLeading, .topTrailing: break
                case .bottom, .bottomLeading, .bottomTrailing: cursor -= extra
                case .center, .leading, .trailing: cursor -= extra / 2
                }
            }
        }

        for child in visible {
            var size = child.minimumSize(horizontal: horizontal, proposedWidth: horizontal ? nil : bounds.width,
                                         proposedHeight: horizontal ? bounds.height : nil)
            if horizontal {
                if widthReduction > 0, child.canReduceWidthForFit { size.width = max(0, size.width - widthReduction) }
                if child.expands(horizontal: true) { size.width += flexLength }
                if child.expands(horizontal: false) { size.height = bounds.height }
                size.height = min(size.height, bounds.height)
                child.place(in: NSRect(x: cursor, y: crossOrigin(for: size, child: child), width: size.width, height: size.height))
                cursor += size.width + stack.spacing
            } else {
                if child.expands(horizontal: false) { size.height += flexLength }
                if child.expands(horizontal: true) { size.width = bounds.width }
                size.width = min(size.width, bounds.width)
                child.place(in: NSRect(x: crossOrigin(for: size, child: child), y: cursor - size.height, width: size.width, height: size.height))
                cursor -= size.height + stack.spacing
            }
        }
    }

    private struct GridLayout {
        var columns: [CGFloat] = []
        var rows: [CGFloat] = []
        var cells: [NSSize] = []
        var size = NSSize.zero
    }

    private func gridLayout(_ grid: HostedGrid, children: [HostedMount], width: CGFloat?) -> GridLayout {
        let count = grid.columns.count
        guard count > 0, !children.isEmpty else { return GridLayout() }
        var intrinsic = Array(repeating: CGFloat.zero, count: count)
        if width == nil {
            for (index, child) in children.enumerated() {
                let column = index % count
                intrinsic[column] = max(intrinsic[column], child.minimumSize(horizontal: false).width)
            }
        }
        let widths = grid.widths(proposedWidth: width, intrinsic: intrinsic)
        var rows = Array(repeating: CGFloat.zero, count: (children.count + count - 1) / count)
        let cells = children.enumerated().map { index, child in
            let size = child.minimumSize(horizontal: false, proposedWidth: widths[index % count])
            rows[index / count] = max(rows[index / count], size.height)
            return size
        }
        let size = NSSize(width: widths.reduce(0, +) + grid.gaps.reduce(0, +),
                          height: rows.reduce(0, +) + CGFloat(rows.count - 1) * grid.spacing)
        return GridLayout(columns: widths, rows: rows, cells: cells, size: size)
    }

    private func layoutGrid(_ grid: HostedGrid, children: [HostedMount]) {
        let layout = gridLayout(grid, children: children, width: bounds.width)
        guard !layout.columns.isEmpty else { return }
        let gaps = grid.gaps
        let origin: CGFloat
        switch grid.alignment {
        case .leading: origin = bounds.minX
        case .center: origin = bounds.midX - layout.size.width / 2
        case .trailing: origin = bounds.maxX - layout.size.width
        }
        var top = bounds.maxY
        var left = origin
        for (index, child) in children.enumerated() {
            let column = index % layout.columns.count
            let row = index / layout.columns.count
            let track = layout.columns[column]
            let rowHeight = layout.rows[row]
            let size = layout.cells[index]
            let width = child.expands(horizontal: true) ? track : min(track, size.width)
            let height = child.expands(horizontal: false) ? rowHeight : size.height
            let alignment = grid.columns[column].alignment ?? .center
            let x: CGFloat
            switch alignment {
            case .leading, .topLeading, .bottomLeading: x = left
            case .trailing, .topTrailing, .bottomTrailing: x = left + track - width
            default: x = left + (track - width) / 2
            }
            let y: CGFloat
            switch alignment {
            case .top, .topLeading, .topTrailing: y = top - height
            case .bottom, .bottomLeading, .bottomTrailing: y = top - rowHeight
            default: y = top - (rowHeight + height) / 2
            }
            child.place(in: NSRect(x: x, y: y, width: width, height: height))
            if column == layout.columns.count - 1 {
                left = origin
                top -= rowHeight + grid.spacing
            } else {
                left += track + gaps[column]
            }
        }
    }

    private func crossOrigin(for size: NSSize, child: HostedMount) -> CGFloat {
        switch stack {
        case .horizontal(.top, _): return bounds.maxY - size.height
        case .horizontal(.center, _): return bounds.midY - size.height / 2
        case .horizontal(.bottom, _): return bounds.minY
        case .horizontal(.firstTextBaseline, _): return bounds.midY - 13 * 0.35 - child.baselineOffset(for: size.height)
        case .vertical(.leading, _): return bounds.minX
        case .vertical(.center, _): return bounds.midX - size.width / 2
        case .vertical(.trailing, _): return bounds.maxX - size.width
        case .overlaid, .grid, .fits: return bounds.minX
        }
    }
}

private final class HostingSheetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PresentedHostingSheet {
    let panel: NSPanel
    var request: HostedSheetRequest

    init(panel: NSPanel, request: HostedSheetRequest) {
        self.panel = panel
        self.request = request
    }
}

open class NSHostingView<Content: View>: NSView, HostingGeometryRoot {
    public var rootView: Content { didSet { render() } }
    public var safeAreaRegions: SafeAreaRegions = .all {
        didSet {
            if safeAreaRegions != oldValue {
                needsLayout = true
                needsDisplay = true
            }
        }
    }
    public var sizingOptions: NSHostingSizingOptions = []
    @_spi(WindowsHosting) public var onFittingSizeChange: (@MainActor (NSSize) -> Void)?
    private var lastFittingSize: NSSize?
    private let mounted = HostedMount()
    private let state = HostingStateContext()
    private var reduceMotionObserver: NSObjectProtocol?
    private var renderGeneration = 0
    private var updateSheetsPending = false
    private var presentedSheets: [[HostedPosition]: PresentedHostingSheet] = [:]

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(frame: .zero)
        clipsToBounds = true
        reduceMotionObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.reduceMotionDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
        frame.size = fittingSize
        lastFittingSize = frame.size
    }

    public required init?(coder: NSCoder) { return nil }

    deinit {
        if let reduceMotionObserver { NotificationCenter.default.removeObserver(reduceMotionObserver) }
        mounted.unmount()
    }

    open override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        render()
    }

    open override var fittingSize: NSSize { mounted.minimumSize(horizontal: true) }

    func fittingSize(proposedWidth: CGFloat?, proposedHeight: CGFloat?) -> NSSize {
        mounted.minimumSize(horizontal: true, proposedWidth: proposedWidth, proposedHeight: proposedHeight)
    }

    open override func layout() {
        super.layout()
        var available = bounds
        if safeAreaRegions.contains(.container) {
            let insets = safeAreaInsets
            available.origin.x += insets.left
            available.origin.y += isFlipped ? insets.top : insets.bottom
            available.size.width = max(0, available.width - insets.left - insets.right)
            available.size.height = max(0, available.height - insets.top - insets.bottom)
        }
        let ideal = mounted.minimumSize(horizontal: true, proposedWidth: available.width, proposedHeight: available.height)
        let width = mounted.expands(horizontal: true) ? available.width : min(ideal.width, available.width)
        let height = mounted.expands(horizontal: false) ? available.height : min(ideal.height, available.height)
        mounted.place(in: NSRect(x: available.midX - width / 2, y: available.midY - height / 2,
                                 width: width, height: height))
    }

    @MainActor open override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    @MainActor open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        if let window, window.backingScaleFactor != 1 { render() }
        state.updateSubscriptions(attached: window != nil)
        state.updateVisibility(window != nil)
        if window == nil { updateSheets() }
        else { scheduleSheetUpdate() }
    }

    private func scheduleSheetUpdate() {
        guard !updateSheetsPending, !state.sheets.isEmpty || !presentedSheets.isEmpty else { return }
        updateSheetsPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateSheetsPending = false
            self.updateSheets()
        }
    }

    @MainActor private func updateSheets() {
        let parent = window
        let requests = state.sheets.filter { $0.isPresented.wrappedValue }
        let wanted = Set(requests.map(\.id))
        for (key, presented) in presentedSheets {
            if parent == nil || presented.panel.sheetParent !== parent || !wanted.contains(key) {
                if let owner = presented.panel.sheetParent { owner.endSheet(presented.panel) }
                else { presentedSheets.removeValue(forKey: key) }
            }
        }
        guard let parent else { return }
        for request in requests where request.isPresented.wrappedValue {
            if let presented = presentedSheets[request.id],
               let controller = presented.panel.contentViewController {
                presented.request = request
                request.updateController(controller)
                continue
            }

            let controller = request.makeController()
            let size = controller.preferredContentSize
            let rect = NSRect(x: 0, y: 0, width: max(1, size.width), height: max(1, size.height))
            let panel = HostingSheetPanel(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
            panel.contentViewController = controller
            let presented = PresentedHostingSheet(panel: panel, request: request)
            presentedSheets[request.id] = presented
            parent.beginSheet(panel) { [weak self, weak presented] _ in
                guard let self, let presented, self.presentedSheets[presented.request.id] === presented else { return }
                self.presentedSheets.removeValue(forKey: presented.request.id)
                let dismissed = presented.request
                if dismissed.isPresented.wrappedValue { dismissed.isPresented.wrappedValue = false }
                dismissed.onDismiss?()
            }
        }
    }

    private func render(transaction: HostedAnimationTransaction? = HostedAnimationTransaction.current) {
        effectiveAppearance.performAsCurrentDrawingAppearance { renderContent(transaction: transaction) }
    }

    private func renderContent(transaction: HostedAnimationTransaction?) {
        let transaction = state.consumeAnimationTransaction() ?? transaction
        state.beginUpdate()
        renderGeneration += 1
        let generation = renderGeneration
        var environment = EnvironmentValues()
        environment.accessibilityReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        environment.displayScale = window?.backingScaleFactor ?? 1
        environment.colorScheme = MainActor.assumeIsolated {
            effectiveAppearance.name == .darkAqua ? .dark : .light
        }
        environment.dismiss = DismissAction { [weak self] in
            guard let sheet = self?.window, let parent = sheet.sheetParent else { return }
            parent.endSheet(sheet)
        }
        withObservationTracking {
            let description = rootView.hostedPresentation(at: HostedIdentity(state: state, environment: environment,
                                                                              animationTransaction: transaction))
            state.finishUpdate()
            state.updateSubscriptions(attached: window != nil)
            mounted.render(description, in: self)
        } onChange: { [weak self] in
            // Observation fires before mutation. Rebuild after it completes,
            // and ignore notifications belonging to a replaced root value.
            let transaction = HostedAnimationTransaction.current
            DispatchQueue.main.async { [weak self] in
                guard let self, self.renderGeneration == generation else { return }
                self.render(transaction: transaction)
            }
        }
        needsLayout = true
        needsDisplay = true
        state.updateVisibility(window != nil)
        state.reportChanges()
        if let onFittingSizeChange {
            let size = fittingSize
            if lastFittingSize != size {
                lastFittingSize = size
                MainActor.assumeIsolated { onFittingSizeChange(size) }
            }
        }
        scheduleSheetUpdate()
    }
}

public struct NSHostingSizingOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let preferredContentSize = Self(rawValue: 1 << 2)
}

open class NSHostingController<Content: View>: NSViewController {
    private let hostingView: NSHostingView<Content>
    public var sizingOptions: NSHostingSizingOptions = [.preferredContentSize]
    public var safeAreaRegions: SafeAreaRegions {
        get { hostingView.safeAreaRegions }
        set { hostingView.safeAreaRegions = newValue }
    }

    public var rootView: Content {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    open override var preferredContentSize: NSSize {
        get { sizingOptions.contains(.preferredContentSize) ? hostingView.fittingSize : super.preferredContentSize }
        set { super.preferredContentSize = newValue }
    }

    open func sizeThatFits(in size: CGSize) -> CGSize {
        let proposedWidth = size.width.isFinite && size.width > 0 ? size.width : nil
        let proposedHeight = size.height.isFinite && size.height > 0 ? size.height : nil
        return hostingView.fittingSize(proposedWidth: proposedWidth, proposedHeight: proposedHeight)
    }

    public init(rootView: Content) {
        hostingView = NSHostingView(rootView: rootView)
        super.init(view: hostingView)
    }
}
