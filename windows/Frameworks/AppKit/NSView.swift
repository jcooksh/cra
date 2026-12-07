import Foundation
#if os(macOS)
import CoreGraphics
#endif

public enum NSUserInterfaceLayoutOrientation: Int, Sendable {
    case horizontal = 0
    case vertical = 1
}

public enum NSLayoutConstraint {
    public typealias Orientation = NSUserInterfaceLayoutOrientation

    public struct Priority: RawRepresentable, Equatable, Hashable, Comparable, Sendable {
        public let rawValue: Float
        public init(rawValue: Float) { self.rawValue = rawValue }
        public init(_ rawValue: Float) { self.rawValue = rawValue }
        public static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
        public static let required = Self(1000)
        public static let defaultHigh = Self(750)
        public static let dragThatCanResizeWindow = Self(510)
        public static let windowSizeStayPut = Self(500)
        public static let dragThatCannotResizeWindow = Self(490)
        public static let defaultLow = Self(250)
        public static let fittingSizeCompression = Self(50)
    }
}

open class NSView: NSResponder, NSAccessibilityProtocol {
    public static let noIntrinsicMetric: CGFloat = -1
    public struct AutoresizingMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let minXMargin = Self(rawValue: 1 << 0)
        public static let width = Self(rawValue: 1 << 1)
        public static let maxXMargin = Self(rawValue: 1 << 2)
        public static let minYMargin = Self(rawValue: 1 << 3)
        public static let height = Self(rawValue: 1 << 4)
        public static let maxYMargin = Self(rawValue: 1 << 5)
    }

    public static let frameDidChangeNotification = Notification.Name("NSViewFrameDidChangeNotification")
    public static let boundsDidChangeNotification = Notification.Name("NSViewBoundsDidChangeNotification")
    public var postsFrameChangedNotifications = false
    public var postsBoundsChangedNotifications = false

    private var settingFrame = false
    private var settingBounds = false
    private var frameRect: NSRect
    private var boundsRect: NSRect
    private weak var attachedWindow: NSWindow?
    public private(set) weak var superview: NSView?
    public private(set) var subviews: [NSView] = []
    open var tag: Int { -1 }

    open func viewWithTag(_ tag: Int) -> NSView? {
        if self.tag == tag { return self }
        for child in subviews {
            if let match = child.viewWithTag(tag) { return match }
        }
        return nil
    }

    public var window: NSWindow? { superview?.window ?? attachedWindow }

    open var isFlipped: Bool { false }
    open class var isCompatibleWithResponsiveScrolling: Bool { false }
    open var isHidden = false {
        didSet {
            if oldValue != isHidden {
                if isHidden { viewDidHide() } else { viewDidUnhide() }
                setNeedsDisplay(bounds)
                window?.invalidateCursorRects(for: self)
            }
        }
    }
    open func viewDidHide() {}
    open func viewDidUnhide() {}
    public var isHiddenOrHasHiddenAncestor: Bool { isHidden || superview?.isHiddenOrHasHiddenAncestor == true }
    public var identifier: NSUserInterfaceItemIdentifier?
    open var fittingSize: NSSize { bounds.size }
    open var intrinsicContentSize: NSSize { NSSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }
    open var firstBaselineOffsetFromTop: CGFloat { 0 }
    open var canBecomeKeyView: Bool { acceptsFirstResponder && !isHiddenOrHasHiddenAncestor }
    open var focusRingMaskBounds: NSRect { .zero }
    open func drawFocusRingMask() {}
    open func noteFocusRingMaskChanged() { needsDisplay = true }
    open func displayIfNeeded() { layoutSubtreeIfNeeded(); needsDisplay = false }
    open func setContentHuggingPriority(_ priority: NSLayoutConstraint.Priority, for orientation: NSLayoutConstraint.Orientation) {}
    open func setContentCompressionResistancePriority(_ priority: NSLayoutConstraint.Priority, for orientation: NSLayoutConstraint.Orientation) {}
    public var layerUsesCoreImageFilters = false
    public weak var enclosingMenuItem: NSMenuItem?
    public private(set) var gestureRecognizers: [NSGestureRecognizer] = []
    open func addGestureRecognizer(_ gestureRecognizer: NSGestureRecognizer) {
        gestureRecognizer.view = self
        gestureRecognizers.append(gestureRecognizer)
    }
    open func removeGestureRecognizer(_ gestureRecognizer: NSGestureRecognizer) {
        gestureRecognizers.removeAll { $0 === gestureRecognizer }
        if gestureRecognizer.view === self { gestureRecognizer.view = nil }
    }
    open var safeAreaInsets: NSEdgeInsets {
        guard let window, window.styleMask.contains(.fullSizeContentView), window.captionContentInset > 0 else {
            return NSEdgeInsets()
        }
        let available = convert(window.contentLayoutRect, from: nil)
        let overlap = isFlipped ? available.minY - bounds.minY : bounds.maxY - available.maxY
        return NSEdgeInsets(top: min(bounds.height, max(0, overlap)), left: 0, bottom: 0, right: 0)
    }

    func invalidateSafeAreaLayout() {
        needsLayout = true
        for child in subviews { child.invalidateSafeAreaLayout() }
    }
    #if os(Windows)
    public var appearance: NSAppearance? {
        didSet { updateAppearance(from: oldValue ?? inheritedAppearance) }
    }
    private var inheritedAppearance: NSAppearance {
        superview?.effectiveAppearance ?? attachedWindow?.effectiveAppearance ?? NSApplication.shared.effectiveAppearance
    }
    public var effectiveAppearance: NSAppearance { appearance ?? inheritedAppearance }

    func inheritedAppearanceChanged(from previous: NSAppearance) {
        if appearance == nil { updateAppearance(from: previous) }
    }

    private func updateAppearance(from previous: NSAppearance) {
        guard effectiveAppearance != previous else { return }
        viewDidChangeEffectiveAppearance()
        setNeedsDisplay(bounds)
        for child in subviews where child.superview === self {
            child.inheritedAppearanceChanged(from: previous)
        }
    }

    open func viewDidChangeEffectiveAppearance() {}
    #endif
    public private(set) var registeredDraggedTypes: [NSPasteboard.PasteboardType] = []

    open func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) {
        registeredDraggedTypes = types
    }

    open func unregisterDraggedTypes() {
        registeredDraggedTypes.removeAll()
    }

    @MainActor open func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    @MainActor open func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    @MainActor open func draggingExited(_ sender: NSDraggingInfo?) {}
    @MainActor open func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    @MainActor open func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    @MainActor open func concludeDragOperation(_ sender: NSDraggingInfo?) {}
    @MainActor open func draggingEnded(_ sender: NSDraggingInfo) {}

    public var toolTip: String?

    private var accessibilityElementOverride: Bool?
    private var accessibilityRoleOverride: NSAccessibility.Role?
    private var accessibilitySubroleOverride: NSAccessibility.Subrole?
    private var accessibilityRoleDescriptionOverride: String?
    private var accessibilityTitleOverride: String?
    private var accessibilityLabelOverride: String?
    private var accessibilityHelpOverride: String?
    private var accessibilityValueOverride: Any?
    private var accessibilityIdentifierOverride: String?
    private var accessibilityChildrenOverride: [Any]?
    private var accessibilityCustomActionsOverride: [NSAccessibilityCustomAction]?
    private var accessibilityEnabledOverride: Bool?
    private var accessibilitySelected = false
    private var accessibilityExpanded = false
    public var accessibilityHiddenFromTree = false {
        didSet { if accessibilityHiddenFromTree != oldValue { invalidateAccessibility() } }
    }

    open func isAccessibilityElement() -> Bool {
        accessibilityElementOverride ?? (accessibilityRole() != nil)
    }

    open func isAccessibilityHidden() -> Bool {
        isHiddenOrHasHiddenAncestor || accessibilityHiddenFromTree
    }

    open func accessibilityCloseButton() -> Any? { nil }
    open func accessibilityMinimizeButton() -> Any? { nil }

    open func accessibilityFrame() -> NSRect {
        let inWindow = convert(bounds, to: nil)
        return window?.convertToScreen(inWindow) ?? inWindow
    }

    open func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool { false }

    open func accessibilityRole() -> NSAccessibility.Role? {
        if let accessibilityRoleOverride { return accessibilityRoleOverride }
        if let button = self as? NSButton { return button.buttonType == .switch ? .checkBox : .button }
        if let field = self as? NSTextField { return field.isEditable || field.isSelectable ? .textField : .staticText }
        if self is NSScrollView { return .scrollArea }
        if self is NSImageView { return accessibilityLabel() == nil ? nil : .image }
        return accessibilityLabelOverride == nil ? nil : .group
    }

    open func accessibilitySubrole() -> NSAccessibility.Subrole? { accessibilitySubroleOverride }
    open func accessibilityRoleDescription() -> String? { accessibilityRoleDescriptionOverride }
    open func accessibilityTitle() -> String? { accessibilityTitleOverride ?? (self as? NSButton)?.title }

    open func accessibilityLabel() -> String? {
        if let accessibilityLabelOverride { return accessibilityLabelOverride }
        if let button = self as? NSButton { return button.title }
        if let field = self as? NSTextField {
            return field.isEditable || field.isSelectable ? field.placeholderString : field.stringValue
        }
        return (self as? NSImageView)?.image?.accessibilityDescription
    }

    open func accessibilityHelp() -> String? { accessibilityHelpOverride ?? toolTip }
    open func accessibilityValue() -> Any? {
        if let accessibilityValueOverride { return accessibilityValueOverride }
        if let field = self as? NSTextField, field.isEditable || field.isSelectable { return field.stringValue }
        return nil
    }
    open func accessibilityIdentifier() -> String { accessibilityIdentifierOverride ?? identifier?.rawValue ?? "" }
    open func accessibilityChildren() -> [Any]? { accessibilityChildrenOverride ?? subviews }
    open func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { accessibilityCustomActionsOverride }
    open func isAccessibilityEnabled() -> Bool { accessibilityEnabledOverride ?? ((self as? NSButton)?.isEnabled ?? true) }
    open func isAccessibilitySelected() -> Bool { accessibilitySelected }
    open func isAccessibilityExpanded() -> Bool { accessibilityExpanded }

    open func setAccessibilityElement(_ value: Bool) { accessibilityElementOverride = value; invalidateAccessibility() }
    open func setAccessibilityRole(_ role: NSAccessibility.Role?) { accessibilityRoleOverride = role; invalidateAccessibility() }
    open func setAccessibilitySubrole(_ subrole: NSAccessibility.Subrole?) { accessibilitySubroleOverride = subrole; invalidateAccessibility() }
    open func setAccessibilityRoleDescription(_ description: String?) { accessibilityRoleDescriptionOverride = description; invalidateAccessibility() }
    open func setAccessibilityTitle(_ title: String?) { accessibilityTitleOverride = title; invalidateAccessibility() }
    open func setAccessibilityLabel(_ label: String?) { accessibilityLabelOverride = label; invalidateAccessibility() }
    open func setAccessibilityHelp(_ help: String?) { accessibilityHelpOverride = help; invalidateAccessibility() }
    open func setAccessibilityValue(_ value: Any?) { accessibilityValueOverride = value; invalidateAccessibility() }
    open func setAccessibilityIdentifier(_ identifier: String?) { accessibilityIdentifierOverride = identifier; invalidateAccessibility() }
    open func setAccessibilityChildren(_ children: [Any]?) { accessibilityChildrenOverride = children; invalidateAccessibility() }
    open func setAccessibilityCustomActions(_ actions: [NSAccessibilityCustomAction]?) { accessibilityCustomActionsOverride = actions; invalidateAccessibility() }
    open func setAccessibilityEnabled(_ enabled: Bool) { accessibilityEnabledOverride = enabled; invalidateAccessibility() }
    open func setAccessibilitySelected(_ selected: Bool) {
        guard selected != accessibilitySelected else { return }
        accessibilitySelected = selected
        invalidateAccessibility()
    }
    open func setAccessibilityExpanded(_ expanded: Bool) {
        guard expanded != accessibilityExpanded else { return }
        accessibilityExpanded = expanded
        invalidateAccessibility()
    }

    open func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        switch attribute {
        case .role: return accessibilityRole()?.rawValue
        case .subrole: return accessibilitySubrole()?.rawValue
        case .roleDescription: return accessibilityRoleDescription()
        case .title: return accessibilityTitle()
        case .description: return accessibilityLabel()
        case .value: return accessibilityValue()
        case .help: return accessibilityHelp()
        case .children: return accessibilityChildren()
        case .identifier: return accessibilityIdentifier()
        default: return nil
        }
    }

    @_spi(WindowsHosting) public var combinesAccessibilityChildren = false {
        didSet { if oldValue != combinesAccessibilityChildren { invalidateAccessibility() } }
    }
    @_spi(WindowsHosting) public var accessibilityActivation: (() -> Void)?

    @MainActor open func accessibilityPerformPress() -> Bool {
        if let accessibilityActivation, isAccessibilityEnabled() {
            accessibilityActivation()
            return true
        }
        guard let button = self as? NSButton, button.isEnabled else { return false }
        button.performClick(nil)
        return true
    }

    func invalidateAccessibility() { window?.platformHost?.invalidateAccessibility() }

    func helpView(at point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: nil)
        let clips = clipsToBounds || layer?.masksToBounds == true || layer?.mask != nil || hostedOpacityMask != nil
        let inside = visibleRect.contains(local)
        if clips && !inside { return nil }
        for child in subviews.reversed() {
            if let target = child.helpView(at: point) { return target }
            if child.hitTest(local) != nil { break }
        }
        return inside && toolTip?.isEmpty == false ? self : nil
    }

    public var clipsToBounds = false { didSet { setNeedsDisplay(bounds) } }
    public var autoresizesSubviews = true
    public var autoresizingMask: AutoresizingMask = []
    public var needsLayout = true {
        didSet { if needsLayout && !oldValue { setNeedsDisplay(bounds) } }
    }
    public var needsDisplay: Bool {
        get { dirty }
        set {
            if newValue { setNeedsDisplay(bounds) }
            else { dirty = false }
        }
    }
    public var wantsLayer = false {
        didSet {
            if wantsLayer && layer == nil {
                let backing = CALayer()
                backing.anchorPoint = .zero
                layer = backing
            }
        }
    }
    public var layer: CALayer? {
        didSet {
            if oldValue?.delegate === self { oldValue?.delegate = nil }
            oldValue?.changed = nil
            oldValue?.presentedViewFrame = nil
            oldValue?.presentedViewOpacity = nil
            layer?.delegate = self
            layer?.presentedViewOpacity = { [weak self] in self?.alphaTransition.map { Float($0.value) } }
            layer?.presentedViewFrame = { [weak self] in self?.frameTransition?.value }
            layer?.changed = { [weak self] in
                if let self { self.setNeedsDisplay(self.bounds) }
            }
            layer?.frame = bounds
            if backingShadow != nil { updateBackingShadow() }
            setNeedsDisplay(bounds)
        }
    }
    private var backingShadow: NSShadow?

    open var shadow: NSShadow? {
        get { backingShadow }
        set {
            guard backingShadow !== newValue else { return }
            backingShadow?.changed = nil
            backingShadow = newValue?.copy() as? NSShadow
            backingShadow?.changed = { [weak self] in self?.updateBackingShadow() }
            updateBackingShadow()
        }
    }

    private func updateBackingShadow() {
        if let shadow = backingShadow {
            layer?.shadowColor = shadow.shadowColor?.cgColor
            layer?.shadowOffset = shadow.shadowOffset
            layer?.shadowRadius = shadow.shadowBlurRadius
        }
        layer?.shadowOpacity = backingShadow == nil ? 0 : 1
        setNeedsDisplay(bounds)
    }
    open var alphaValue: CGFloat {
        get { alpha }
        set { setAlpha(newValue) }
    }

    private var alpha: CGFloat = 1
    private var dirty = true
    private var cursorRectsDirty = true
    private var trackingAreasDirty = true
    private var cursorRects: [(NSRect, NSCursor)] = []
    public private(set) var trackingAreas: [NSTrackingArea] = []

    public override convenience init() { self.init(frame: .zero) }

    public init(frame: NSRect) {
        frameRect = frame
        boundsRect = NSRect(origin: .zero, size: frame.size)
        super.init()
    }

    public required init?(coder: NSCoder) {
        guard coder.allowsKeyedCoding else { return nil }
        frameRect = .zero
        boundsRect = .zero
        super.init()
    }

    open var frame: NSRect {
        get { frameRect }
        set {
            let old = frameRect
            let nested = settingFrame
            settingFrame = true
            // Cocoa sends both messages, even for an unchanged frame. Cra's
            // pane cards and sidebar rows override these to track their shadows.
            setFrameOrigin(newValue.origin)
            setFrameSize(newValue.size)
            settingFrame = nested
            if old != frameRect { frameChanged(from: old) }
        }
    }

    open func setFrameOrigin(_ newOrigin: NSPoint) {
        guard frameRect.origin != newOrigin else { return }
        let old = frameRect
        let oldArea = convert(boundsRect, to: nil)
        frameRect.origin = newOrigin
        geometryChanged(oldArea: oldArea)
        frameChanged(from: old)
    }

    open func setFrameSize(_ newSize: NSSize) {
        let old = frameRect
        let oldSize = old.size
        guard oldSize != newSize else { return }
        let oldBounds = boundsRect
        let oldArea = convert(oldBounds, to: nil)
        frameRect.size = newSize
        boundsRect.size = NSSize(
            width: oldSize.width == 0 ? newSize.width : oldBounds.width * newSize.width / oldSize.width,
            height: oldSize.height == 0 ? newSize.height : oldBounds.height * newSize.height / oldSize.height)
        if autoresizesSubviews { resizeSubviews(withOldSize: oldBounds.size) }
        needsLayout = true
        layer?.frame = bounds
        geometryChanged(oldArea: oldArea)
        frameChanged(from: old)
    }

    private func frameChanged(from old: NSRect) {
        guard !settingFrame else { return }
        prepareFrameTransition(from: old, to: frameRect)
        if postsFrameChangedNotifications {
            NotificationCenter.default.post(name: Self.frameDidChangeNotification, object: self)
        }
        (superview as? NSClipView)?.documentFrameChanged(self)
    }

    open var bounds: NSRect {
        get { boundsRect }
        set {
            let old = boundsRect
            let nested = settingBounds
            settingBounds = true
            setBoundsSize(newValue.size)
            setBoundsOrigin(newValue.origin)
            settingBounds = nested
            if old != boundsRect { boundsChanged() }
        }
    }

    open func setBoundsOrigin(_ newOrigin: NSPoint) {
        applyBounds(NSRect(origin: newOrigin, size: boundsRect.size))
    }

    open func setBoundsSize(_ newSize: NSSize) {
        let old = boundsRect
        let size = NSSize(width: newSize.width == 0 ? frameRect.width : newSize.width,
                          height: newSize.height == 0 ? frameRect.height : newSize.height)
        guard size != old.size else { return }
        let origin = NSPoint(x: old.width == 0 ? old.origin.x : old.origin.x * size.width / old.width,
                             y: old.height == 0 ? old.origin.y : old.origin.y * size.height / old.height)
        applyBounds(NSRect(origin: origin, size: size))
    }

    private func applyBounds(_ value: NSRect) {
        let old = boundsRect
        guard old != value else { return }
        let oldArea = convert(old, to: nil)
        boundsRect = value
        if old.size != value.size && autoresizesSubviews { resizeSubviews(withOldSize: old.size) }
        needsLayout = true
        layer?.frame = bounds
        geometryChanged(oldArea: oldArea)
        boundsChanged()
    }

    private func boundsChanged() {
        if !settingBounds && postsBoundsChangedNotifications {
            NotificationCenter.default.post(name: Self.boundsDidChangeNotification, object: self)
        }
    }

    @discardableResult
    public func scrollToVisible(_ rect: NSRect) -> Bool {
        var ancestor = superview
        while let view = ancestor {
            if let clip = view as? NSClipView {
                return clip.reveal(convert(rect, to: clip))
            }
            ancestor = view.superview
        }
        return false
    }

    public var visibleRect: NSRect {
        guard !isHiddenOrHasHiddenAncestor else { return .zero }
        var visible = bounds
        var parent = superview
        while let ancestor = parent, !visible.isEmpty {
            if ancestor.clipsToBounds || ancestor.superview == nil {
                visible = visible.intersection(convert(ancestor.bounds, from: ancestor))
            }
            parent = ancestor.superview
        }
        return visible.isNull ? .zero : visible
    }

    private func geometryChanged(oldArea: NSRect) {
        cursorRectsDirty = true
        trackingAreasDirty = true
        window?.invalidateContents(oldArea)
        setNeedsDisplay(bounds)
    }

    open func resizeSubviews(withOldSize oldSize: NSSize) {
        let delta = NSSize(width: bounds.width - oldSize.width, height: bounds.height - oldSize.height)
        for child in subviews {
            let rect = child.frame
            let mask = child.autoresizingMask
            let x = NSView.resizedAxis(origin: rect.origin.x - bounds.minX, size: rect.width, container: oldSize.width,
                                      delta: delta.width,
                                      flexible: (mask.contains(.minXMargin), mask.contains(.width), mask.contains(.maxXMargin)))
            let y = NSView.resizedAxis(origin: rect.origin.y - bounds.minY, size: rect.height, container: oldSize.height,
                                      delta: delta.height,
                                      flexible: (mask.contains(.minYMargin), mask.contains(.height), mask.contains(.maxYMargin)))
            child.frame = NSRect(x: x.0 + bounds.minX, y: y.0 + bounds.minY, width: x.1, height: y.1)
        }
    }

    private static func resizedAxis(origin: CGFloat, size: CGFloat, container: CGFloat, delta: CGFloat,
                                    flexible: (Bool, Bool, Bool)) -> (CGFloat, CGFloat) {
        let weights = [flexible.0 ? max(0, origin) : 0, flexible.1 ? max(0, size) : 0,
                       flexible.2 ? max(0, container - origin - size) : 0]
        let total = weights[0] + weights[1] + weights[2]
        let flexibleCount = [flexible.0, flexible.1, flexible.2].filter { $0 }.count
        guard flexibleCount > 0 else { return (origin, size) }
        let originDelta = flexible.0 ? (total > 0 ? delta * weights[0] / total : delta / CGFloat(flexibleCount)) : 0
        let sizeDelta = flexible.1 ? (total > 0 ? delta * weights[1] / total : delta / CGFloat(flexibleCount)) : 0
        return (origin + originDelta, max(0, size + sizeDelta))
    }

    public func addSubview(_ view: NSView) { addSubview(view, positioned: .above, relativeTo: nil) }

    public func addSubview(_ view: NSView, positioned place: NSWindowOrderingMode, relativeTo sibling: NSView?) {
        guard self !== view, !isDescendant(of: view), sibling !== view else { return }
        if let caption = view as? WindowsCaptionButton {
            caption.reportUnsupportedLayout()
            return
        }
        if place == .out {
            if view.superview === self { view.removeFromSuperview() }
            return
        }
        if view.superview === self {
            subviews.removeAll { $0 === view }
        } else {
            #if os(Windows)
            let oldAppearance = view.effectiveAppearance
            #endif
            let oldWindow = view.window
            let newWindow = window
            view.viewWillMove(toSuperview: self)
            if oldWindow !== newWindow { view.notifyWindowWillChange(to: newWindow) }
            view.superview?.detachChild(view)
            if view.attachedWindow?.contentView === view { view.attachedWindow?.detachContent(view) }
            view.attachedWindow = nil
            view.superview = self
            let index = insertionIndex(place, sibling: sibling)
            subviews.insert(view, at: index)
            didAddSubview(view)
            view.viewDidMoveToSuperview()
            if oldWindow !== newWindow { view.notifyWindowDidChange() }
            #if os(Windows)
            view.inheritedAppearanceChanged(from: oldAppearance)
            #endif
            view.invalidateInteractionGeometry()
            setNeedsDisplay(bounds)
            return
        }
        subviews.insert(view, at: insertionIndex(place, sibling: sibling))
        setNeedsDisplay(bounds)
    }

    private func insertionIndex(_ place: NSWindowOrderingMode, sibling: NSView?) -> Int {
        guard let sibling, let index = subviews.firstIndex(where: { $0 === sibling }) else {
            return place == .above ? subviews.count : 0
        }
        return place == .above ? index + 1 : index
    }

    private func detachChild(_ view: NSView) {
        let oldArea = view.convert(view.bounds, to: nil)
        subviews.removeAll { $0 === view }
        view.superview = nil
        window?.invalidateContents(oldArea)
    }

    public func removeFromSuperview() {
        guard let parent = superview else { return }
        #if os(Windows)
        let oldAppearance = effectiveAppearance
        #endif
        let hadWindow = window != nil
        viewWillMove(toSuperview: nil)
        if hadWindow { notifyWindowWillChange(to: nil) }
        parent.detachChild(self)
        viewDidMoveToSuperview()
        if hadWindow { notifyWindowDidChange() }
        #if os(Windows)
        inheritedAppearanceChanged(from: oldAppearance)
        #endif
        invalidateInteractionGeometry()
    }

    func attach(to window: NSWindow?) {
        guard attachedWindow !== window else { return }
        #if os(Windows)
        let oldAppearance = effectiveAppearance
        #endif
        notifyWindowWillChange(to: window)
        attachedWindow = window
        notifyWindowDidChange()
        #if os(Windows)
        inheritedAppearanceChanged(from: oldAppearance)
        #endif
        invalidateInteractionGeometry()
    }

    private func notifyWindowWillChange(to window: NSWindow?) {
        if let oldWindow = self.window, oldWindow !== window {
            MainActor.assumeIsolated { oldWindow.clearResponder(leaving: self) }
        }
        viewWillMove(toWindow: window)
        for view in subviews { view.notifyWindowWillChange(to: window) }
    }

    private func notifyWindowDidChange() {
        MainActor.assumeIsolated {
            viewDidMoveToWindow()
            if window != nil { viewDidChangeBackingProperties() }
        }
        for view in subviews { view.notifyWindowDidChange() }
    }

    func notifyBackingPropertiesChanged() {
        MainActor.assumeIsolated { viewDidChangeBackingProperties() }
        for view in subviews { view.notifyBackingPropertiesChanged() }
    }

    open func didAddSubview(_ subview: NSView) {}
    open func viewWillMove(toSuperview newSuperview: NSView?) {}
    open func viewDidMoveToSuperview() {}
    open func viewWillMove(toWindow newWindow: NSWindow?) {}
    @MainActor open func viewDidMoveToWindow() {}
    @MainActor open func viewDidChangeBackingProperties() {}

    public func isDescendant(of view: NSView) -> Bool {
        var candidate: NSView? = self
        while let element = candidate {
            if element === view { return true }
            candidate = element.superview
        }
        return false
    }

    public func convert(_ point: NSPoint, from source: NSView?) -> NSPoint {
        if source === self { return point }
        var coordinate = source?.pointInWindow(point) ?? point
        if let origin = source?.window, let target = window, origin !== target {
            coordinate = target.convertPoint(fromScreen: origin.convertPoint(toScreen: coordinate))
        }
        return pointFromWindow(coordinate)
    }

    public func convert(_ point: NSPoint, to target: NSView?) -> NSPoint {
        if let target { return target.convert(point, from: self) }
        return pointInWindow(point)
    }

    public func convert(_ rect: NSRect, from source: NSView?) -> NSRect {
        NSView.transformed(rect) { convert($0, from: source) }
    }

    public func convert(_ rect: NSRect, to target: NSView?) -> NSRect {
        NSView.transformed(rect) { convert($0, to: target) }
    }

    public func convert(_ size: NSSize, from source: NSView?) -> NSSize {
        let a = convert(NSPoint.zero, from: source)
        let b = convert(NSPoint(x: size.width, y: size.height), from: source)
        return NSSize(width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    public func convert(_ size: NSSize, to target: NSView?) -> NSSize {
        let a = convert(NSPoint.zero, to: target)
        let b = convert(NSPoint(x: size.width, y: size.height), to: target)
        return NSSize(width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    public func convertToLayer(_ point: NSPoint) -> NSPoint { point }
    public func convertToLayer(_ size: NSSize) -> NSSize { size }
    public func convertToLayer(_ rect: NSRect) -> NSRect { rect }
    public func convertFromLayer(_ point: NSPoint) -> NSPoint { point }
    public func convertFromLayer(_ size: NSSize) -> NSSize { size }
    public func convertFromLayer(_ rect: NSRect) -> NSRect { rect }

    public func backingAlignedRect(_ rect: NSRect, options: AlignmentOptions) -> NSRect {
        let scale = window?.backingScaleFactor ?? 1
        guard scale.isFinite, scale > 0 else { return rect }
        let scaled = NSRect(x: rect.origin.x * scale, y: rect.origin.y * scale,
                            width: rect.width * scale, height: rect.height * scale)
        let minX = options.contains(.alignAllEdgesInward) ? ceil(scaled.minX) :
            (options.contains(.alignAllEdgesOutward) ? floor(scaled.minX) : scaled.minX.rounded())
        let minY = options.contains(.alignAllEdgesInward) ? ceil(scaled.minY) :
            (options.contains(.alignAllEdgesOutward) ? floor(scaled.minY) : scaled.minY.rounded())
        let maxX = options.contains(.alignAllEdgesInward) ? floor(scaled.maxX) :
            (options.contains(.alignAllEdgesOutward) ? ceil(scaled.maxX) : scaled.maxX.rounded())
        let maxY = options.contains(.alignAllEdgesInward) ? floor(scaled.maxY) :
            (options.contains(.alignAllEdgesOutward) ? ceil(scaled.maxY) : scaled.maxY.rounded())
        return NSRect(x: minX / scale, y: minY / scale,
                      width: max(0, maxX - minX) / scale, height: max(0, maxY - minY) / scale)
    }

    @discardableResult
    open func autoscroll(with event: NSEvent) -> Bool { false }

    private static func transformed(_ rect: NSRect, by transform: (NSPoint) -> NSPoint) -> NSRect {
        guard !rect.isNull else { return .null }
        let a = transform(NSPoint(x: rect.minX, y: rect.minY))
        let b = transform(NSPoint(x: rect.maxX, y: rect.minY))
        let c = transform(NSPoint(x: rect.minX, y: rect.maxY))
        let d = transform(NSPoint(x: rect.maxX, y: rect.maxY))
        let left = min(a.x, b.x, c.x, d.x)
        let bottom = min(a.y, b.y, c.y, d.y)
        return NSRect(x: left, y: bottom, width: max(a.x, b.x, c.x, d.x) - left,
                      height: max(a.y, b.y, c.y, d.y) - bottom)
    }

    private var scaleX: CGFloat { frameRect.width > 0 && boundsRect.width > 0 ? frameRect.width / boundsRect.width : 1 }
    private var scaleY: CGFloat { frameRect.height > 0 && boundsRect.height > 0 ? frameRect.height / boundsRect.height : 1 }
    private var changesOrientation: Bool { isFlipped != (superview?.isFlipped ?? false) }

    private func pointInWindow(_ point: NSPoint) -> NSPoint {
        let point = hostedLocalRotation.map { point.applying($0) } ?? point
        let dy = (point.y - boundsRect.minY) * scaleY
        let parentPoint = NSPoint(x: frameRect.minX + (point.x - boundsRect.minX) * scaleX,
                                  y: changesOrientation ? frameRect.maxY - dy : frameRect.minY + dy)
        return superview?.pointInWindow(parentPoint) ?? parentPoint
    }

    private func pointFromWindow(_ point: NSPoint) -> NSPoint {
        let parentPoint = superview?.pointFromWindow(point) ?? point
        let dy = changesOrientation ? frameRect.maxY - parentPoint.y : parentPoint.y - frameRect.minY
        let local = NSPoint(x: boundsRect.minX + (parentPoint.x - frameRect.minX) / scaleX,
                            y: boundsRect.minY + dy / scaleY)
        return hostedLocalRotation.map { local.applying($0.inverted()) } ?? local
    }

    private var drawnFrame: NSRect { frameTransition?.value ?? frameRect }

    var drawnBounds: NSRect {
        guard frameTransition != nil else { return boundsRect }
        let frame = drawnFrame
        return NSRect(origin: boundsRect.origin, size: NSSize(width: frame.width / scaleX, height: frame.height / scaleY))
    }

    /// Presentation geometry affects painting while AppKit lays out and dispatches input in model coordinates.
    func backingGeometry(includesLayerTransforms: Bool = true) -> (transform: CGAffineTransform, hasTransform: Bool)? {
        let parent: (CGAffineTransform, Bool)
        if let superview {
            guard let geometry = superview.backingGeometry(includesLayerTransforms: includesLayerTransforms) else { return nil }
            parent = (geometry.transform, geometry.hasTransform)
        } else {
            parent = (.identity, false)
        }
        let layerTransform = includesLayerTransforms ? layer?.presentationTransform ?? CATransform3DIdentity : CATransform3DIdentity
        let changed = !CATransform3DIsIdentity(layerTransform)
        let frame = drawnFrame
        let y = changesOrientation ? -scaleY : scaleY
        let layout = CGAffineTransform(a: scaleX, b: 0, c: 0, d: y,
                                       tx: frame.minX - boundsRect.minX * scaleX,
                                       ty: (changesOrientation ? frame.maxY : frame.minY) - boundsRect.minY * y)
        let rotation = hostedLocalRotation
        let transformedLayout = rotation.map { $0.concatenating(layout) } ?? layout
        var transform = transformedLayout
        if changed, let layer {
            guard let affine = layerTransform.planarAffine, affine.a * affine.d - affine.b * affine.c != 0 else { return nil }
            // The backing layer is placed in its parent's coordinates, even when its view draws flipped.
            let x = frame.minX + frame.width * layer.anchorPoint.x
            let y = frame.minY + frame.height * layer.anchorPoint.y
            transform = transformedLayout.concatenating(CGAffineTransform(translationX: -x, y: -y))
                .concatenating(affine)
                .concatenating(CGAffineTransform(translationX: x, y: y))
        }
        return (transform.concatenating(parent.0), changed || rotation != nil || frame != frameRect || parent.1)
    }

    private var hostedRotation: (radians: CGFloat, anchor: CGPoint)?

    @_spi(WindowsHosting) public func setHostedRotation(_ radians: CGFloat, anchor: CGPoint) {
        let radians = radians.isFinite ? radians.truncatingRemainder(dividingBy: 2 * .pi) : 0
        let anchor = anchor.x.isFinite && anchor.y.isFinite ? anchor : CGPoint(x: 0.5, y: 0.5)
        if radians == 0 && hostedRotation == nil { return }
        guard hostedRotation?.radians != radians || hostedRotation?.anchor != anchor else { return }
        let oldArea = convert(bounds, to: nil)
        hostedRotation = radians == 0 ? nil : (radians, anchor)
        window?.invalidateContents(oldArea)
        setNeedsDisplay(bounds)
        invalidateInteractionGeometry()
    }

    private var hostedLocalRotation: CGAffineTransform? {
        guard let rotation = hostedRotation else { return nil }
        let pivotX = boundsRect.minX + rotation.anchor.x * boundsRect.width
        let anchorY = isFlipped ? rotation.anchor.y : 1 - rotation.anchor.y
        let pivotY = boundsRect.minY + anchorY * boundsRect.height
        let angle = isFlipped ? rotation.radians : -rotation.radians
        return CGAffineTransform(translationX: -pivotX, y: -pivotY)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: pivotX, y: pivotY))
    }

    /// A detached view provides per-pixel alpha for this view and its descendants.
    @_spi(WindowsHosting) public var hostedOpacityMask: NSView? {
        didSet { if hostedOpacityMask !== oldValue { setNeedsDisplay(bounds) } }
    }

    private var hostedBlur: (radius: CGFloat, opaque: Bool)?

    @_spi(WindowsHosting) public func setHostedBlur(radius: CGFloat, opaque: Bool) {
        let radius = radius.isFinite ? max(0, radius) : 0
        guard hostedBlur?.radius != radius || hostedBlur?.opaque != opaque else { return }
        hostedBlur = radius > 0 ? (radius, opaque) : nil
        setNeedsDisplay(bounds)
    }

    @_spi(WindowsHosting) public var hostedDrag: HostedDragAction?
    @_spi(WindowsHosting) public weak var hostedBackgroundDragView: NSView?
    @_spi(WindowsHosting) public var hostedTap: ((Int) -> Void)?
    @_spi(WindowsHosting) public var participatesInHitTesting = true
    @_spi(WindowsHosting) public var hitTestRegion: ((_ point: CGPoint) -> Bool)?

    open func hitTest(_ point: NSPoint) -> NSView? {
        guard participatesInHitTesting, !isHiddenOrHasHiddenAncestor else { return nil }
        let local = convert(point, from: superview)
        let insideBounds = bounds.contains(local)
        let clips = clipsToBounds || layer?.masksToBounds == true || layer?.mask != nil || hostedOpacityMask != nil
        if clips && !insideBounds { return nil }
        if hitTestRegion?(local) == false { return nil }
        for child in subviews.reversed() where !child.isHidden {
            if let hit = child.hitTest(local) { return hit }
        }
        return insideBounds ? self : nil
    }

    open var mouseDownCanMoveWindow: Bool { true }
    @MainActor open override var nextResponder: NSResponder? {
        if let superview { return superview }
        return window
    }

    @MainActor open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        subviews.reversed().contains { !$0.isHidden && $0.performKeyEquivalent(with: event) }
    }

    @MainActor func appendKeyViews(to views: inout [NSView]) {
        guard !isHidden else { return }
        if acceptsFirstResponder { views.append(self) }
        for view in subviews { view.appendKeyViews(to: &views) }
    }

    @MainActor open var needsPanelToBecomeKey: Bool { false }

    open func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    open func mouseDown(with event: NSEvent) {}
    open func mouseDragged(with event: NSEvent) {}
    open func mouseUp(with event: NSEvent) {}
    open var menu: NSMenu?
    @_spi(WindowsHosting) public var hostedContextMenu: (() -> NSMenu)?
    @MainActor open func menu(for event: NSEvent) -> NSMenu? { hostedContextMenu?() ?? menu }
    @MainActor open func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {}
    @MainActor open func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {}
    @MainActor open func rightMouseDown(with event: NSEvent) {
        if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        else { superview?.rightMouseDown(with: event) }
    }
    @MainActor open func rightMouseUp(with event: NSEvent) { superview?.rightMouseUp(with: event) }
    @MainActor open func rightMouseDragged(with event: NSEvent) { superview?.rightMouseDragged(with: event) }
    @MainActor open func otherMouseDown(with event: NSEvent) { superview?.otherMouseDown(with: event) }
    @MainActor open func otherMouseUp(with event: NSEvent) { superview?.otherMouseUp(with: event) }
    @MainActor open func otherMouseDragged(with event: NSEvent) { superview?.otherMouseDragged(with: event) }
    func cancelPointerTracking() {}
    open func cursorUpdate(with event: NSEvent) {}

    open func resetCursorRects() {}
    public func addCursorRect(_ rect: NSRect, cursor: NSCursor) { cursorRects.append((rect, cursor)) }
    public func discardCursorRects() { cursorRects.removeAll() }

    func invalidateCursorGeometry() { cursorRectsDirty = true }

    func cursorForPoint(_ point: NSPoint) -> NSCursor? {
        if cursorRectsDirty {
            cursorRectsDirty = false
            discardCursorRects()
            resetCursorRects()
        }
        let local = convert(point, from: nil)
        return cursorRects.reversed().first { $0.0.contains(local) }?.1
    }

    open func updateTrackingAreas() {}
    public func addTrackingArea(_ area: NSTrackingArea) { trackingAreas.append(area) }
    public func removeTrackingArea(_ area: NSTrackingArea) { trackingAreas.removeAll { $0 === area } }

    private func invalidateInteractionGeometry() {
        trackingAreasDirty = true
        cursorRectsDirty = true
        for child in subviews { child.invalidateInteractionGeometry() }
    }

    func collectTrackingAreas(at point: NSPoint, key: Bool, into result: inout [NSTrackingArea]) {
        guard participatesInHitTesting, !isHidden else { return }
        if trackingAreasDirty {
            trackingAreasDirty = false
            updateTrackingAreas()
        }
        let localPoint = convert(point, from: nil)
        for area in trackingAreas where key || area.options.contains(.activeAlways) {
            let rect = area.options.contains(.inVisibleRect) ? visibleRect : area.rect
            if rect.contains(localPoint) { result.append(area) }
        }
        for child in subviews { child.collectTrackingAreas(at: point, key: key, into: &result) }
    }

    open func layout() {}
    public func layoutSubtreeIfNeeded() {
        if needsLayout {
            needsLayout = false
            layout()
        }
        for child in subviews { child.layoutSubtreeIfNeeded() }
    }

    @MainActor open func draw(_ dirtyRect: NSRect) {}

    public func setNeedsDisplay(_ rect: NSRect) {
        dirty = true
        window?.invalidateContents(convert(rect, to: nil))
    }

    public func animator() -> NSViewAnimator { NSViewAnimator(self) }

    private var frameTransition: LayerTransition<NSRect>?
    private var alphaTransition: LayerTransition<CGFloat>?

    private func prepareFrameTransition(from old: NSRect, to target: NSRect) {
        let from = frameTransition?.value ?? old
        guard let context = NSAnimationContext.active, context.changesAreAnimated(in: self),
              window?.isVisible == true, from != target else {
            frameTransition = nil
            return
        }
        frameTransition = CATransaction.animate(from: from, to: target, interpolate: Self.interpolateFrame,
                                                 viewContext: context, redraw: { [weak self] in self?.invalidateViewAnimation() })
    }

    private static func interpolateFrame(_ from: NSRect, _ to: NSRect, _ progress: CGFloat) -> NSRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        return NSRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                      width: mix(from.width, to.width), height: mix(from.height, to.height))
    }

    private func invalidateViewAnimation() {
        if frameTransition?.isFinished == true { frameTransition = nil }
        if alphaTransition?.isFinished == true { alphaTransition = nil }
        if let window {
            window.invalidateContents(window.contentView?.bounds ?? frameRect)
        }
    }

    private func setAlpha(_ value: CGFloat) {
        let next = value.isFinite ? min(1, max(0, value)) : 0
        let animation = NSAnimationContext.active.flatMap { $0.changesAreAnimated(in: self) ? $0 : nil }
        guard next != alpha else { return }
        let from = alphaTransition?.value ?? alpha
        alpha = next
        alphaTransition = animation.flatMap { context in
            guard window?.isVisible == true, from != next else { return nil }
            return CATransaction.animate(from: from, to: next,
                                         interpolate: { $0 + ($1 - $0) * $2 }, viewContext: context,
                                         redraw: { [weak self] in self?.invalidateViewAnimation() })
        }
        setNeedsDisplay(bounds)
    }

    func render(clip: NSRect, opacity: CGFloat, includesOwnOpacity: Bool = true,
                bypassesOwnBitmapEffect: Bool = false, drawLayer: (NSViewLayerSnapshot) -> Void,
                drawBacking: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                drawControl: ((NSView, NSRect, NSRect, CGFloat) -> Void)? = nil,
                drawView: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                drawMaterial: ((NSView, NSRect, NSRect, CGFloat) -> Void)? = nil,
                drawShadow: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                drawBitmapEffect: ((NSView, ViewBitmapEffect, NSRect, CGFloat) -> Void)? = nil,
                drawSublayer: ((NSView, CALayer, NSRect, CGFloat) -> Void)? = nil,
                pushLayerMask: ((NSView, CALayer) -> Int32?)? = nil,
                pushBoundsClip: ((NSView) -> Int32?)? = nil,
                popLayerMask: ((Int32) -> Void)? = nil) {
        guard !isHidden, !clip.isEmpty else { return }
        let opacity = includesOwnOpacity
            ? opacity * (alphaTransition?.value ?? alpha) * CGFloat(layer?.presentationOpacity ?? 1)
            : opacity
        let usesPresentation = drawBacking != nil || drawControl != nil
        let geometry = usesPresentation ? backingGeometry(includesLayerTransforms: drawBacking != nil) : nil
        if usesPresentation && geometry == nil { return }
        let visualTransform = geometry?.hasTransform == true ? geometry?.transform : nil
        func visualRect(_ rect: NSRect) -> NSRect {
            visualTransform.map { rect.applying($0) } ?? convert(rect, to: nil)
        }
        let layoutBounds = usesPresentation ? drawnBounds : bounds
        let rect = visualRect(layoutBounds)
        let intersection = rect.intersection(clip)
        if !bypassesOwnBitmapEffect {
            // A gradient mask needs alpha compositing; a native clip region only
            // represents binary coverage. Include its overhang in the dirty clip.
            if let mask = layer?.mask as? CAGradientLayer, !NSGraphicsContext.isOpaqueGradientMask(mask) {
                if opacity > 0 { drawBitmapEffect?(self, .layerMask(mask), clip, opacity) }
                return
            }
            if let mask = hostedOpacityMask {
                if opacity > 0, !intersection.isEmpty { drawBitmapEffect?(self, .mask(mask), intersection, opacity) }
                return
            }
            if let blur = hostedBlur {
                if opacity > 0 { drawBitmapEffect?(self, .blur(radius: blur.radius, opaque: blur.opaque), clip, opacity) }
                return
            }
            if hostedRotation != nil {
                if opacity > 0 { drawBitmapEffect?(self, .rotation, clip, opacity) }
                return
            }
        }
        let layer = self.layer
        if shadow != nil, opacity > 0 { drawShadow?(self, clip, opacity) }
        func sublayerClip(_ sublayer: CALayer) -> CGRect {
            guard layer?.masksToBounds != true, !clipsToBounds else { return intersection }
            let castsShadow = sublayer.hasShadowInTree
            guard castsShadow || sublayer is CAGradientLayer else { return intersection }
            // Shadows and the capture bubble's glows can extend beyond the owning view.
            let rect = castsShadow ? NSGraphicsContext.layerPaintBounds(sublayer) : sublayer.presentationFrame
            if let layer, let transform = layer.sublayerPlacement(in: layoutBounds.size, transform: layer.presentationSublayerTransform) {
                return clip.intersection(visualRect(rect.applying(transform)))
            }
            return clip.intersection(visualRect(rect))
        }
        var boundsClip: Int32?
        let clipsRoundedCorners = layer?.masksToBounds == true && layer?.roundsCorners == true
        if clipsRoundedCorners || (visualTransform != nil && (clipsToBounds || layer?.masksToBounds == true)),
           let pushBoundsClip {
            guard let state = pushBoundsClip(self) else { return }
            boundsClip = state
        }
        defer { if let boundsClip { popLayerMask?(boundsClip) } }
        var maskState: Int32?
        if let mask = layer?.mask,
           !(bypassesOwnBitmapEffect && mask is CAGradientLayer && !NSGraphicsContext.isOpaqueGradientMask(mask)),
           let pushLayerMask {
            guard let state = pushLayerMask(self, mask) else { return }
            maskState = state
        }
        defer { if let maskState { popLayerMask?(maskState) } }
        if !intersection.isEmpty, opacity > 0 {
            drawMaterial?(self, rect, intersection, opacity)
            if let layer, layer.backgroundColor != nil || layer.borderColor != nil || layer.hasShadow {
                if visualTransform != nil || layer.usesCustomCornerPath || layer.hasShadow, let drawBacking {
                    drawBacking(self, layer.hasShadow && !clipsToBounds ? clip : intersection, opacity)
                } else {
                    drawLayer(NSViewLayerSnapshot(rect: rect, clip: clip, fill: layer.backgroundColor.flatMap(NSColor.init(cgColor:)),
                                                 border: layer.borderColor.flatMap(NSColor.init(cgColor:)), borderWidth: layer.borderWidth,
                                                 cornerRadius: layer.cornerRadius, opacity: opacity))
                }
            }
            for sublayer in layer?.orderedSublayers ?? [] where sublayer.zPosition < 0 {
                drawSublayer?(self, sublayer, sublayerClip(sublayer), opacity)
            }
            dirty = false
            effectiveAppearance.performAsCurrentDrawingAppearance {
                if let drawControl { drawControl(self, rect, clip, opacity) }
                else if let drawView { drawView(self, intersection, opacity) }
                else { draw(convert(intersection, from: nil)) }
            }
        }
        let childClip = clipsToBounds || layer?.masksToBounds == true ? intersection : clip
        if opacity > 0 {
            for child in subviews {
                child.render(clip: childClip, opacity: opacity, drawLayer: drawLayer, drawBacking: drawBacking,
                             drawControl: drawControl, drawView: drawView, drawMaterial: drawMaterial,
                             drawShadow: drawShadow, drawBitmapEffect: drawBitmapEffect,
                             drawSublayer: drawSublayer, pushLayerMask: pushLayerMask,
                             pushBoundsClip: pushBoundsClip, popLayerMask: popLayerMask)
            }
            for sublayer in layer?.orderedSublayers ?? [] where sublayer.zPosition >= 0 {
                drawSublayer?(self, sublayer, sublayerClip(sublayer), opacity)
            }
        }
    }
}


enum ViewBitmapEffect {
    case mask(NSView)
    case layerMask(CALayer)
    case rotation
    case blur(radius: CGFloat, opaque: Bool)
}
