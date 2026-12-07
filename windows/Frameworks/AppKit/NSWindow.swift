import Dispatch
import Foundation
import WinHost
#if os(Windows)
import WinSDK
#elseif os(macOS)
import CoreGraphics
#endif

public extension RunLoop.Mode {
    static let eventTracking = RunLoop.Mode(rawValue: "NSEventTrackingRunLoopMode")
}

open class NSWindow: NSResponder, NSAccessibilityProtocol {
    public typealias BackingStoreType = NSBackingStoreType
    public static let willMoveNotification = Notification.Name("NSWindowWillMoveNotification")
    public static let didMoveNotification = Notification.Name("NSWindowDidMoveNotification")
    public static let didResizeNotification = Notification.Name("NSWindowDidResizeNotification")
    public static let willCloseNotification = Notification.Name("NSWindowWillCloseNotification")
    public static let didBecomeMainNotification = Notification.Name("NSWindowDidBecomeMainNotification")
    public static let didResignMainNotification = Notification.Name("NSWindowDidResignMainNotification")
    public static let didBecomeKeyNotification = Notification.Name("NSWindowDidBecomeKeyNotification")
    public static let didResignKeyNotification = Notification.Name("NSWindowDidResignKeyNotification")
    public static let didChangeOcclusionStateNotification = Notification.Name("NSWindowDidChangeOcclusionStateNotification")
    public static let didMiniaturizeNotification = Notification.Name("NSWindowDidMiniaturizeNotification")
    public static let didDeminiaturizeNotification = Notification.Name("NSWindowDidDeminiaturizeNotification")
    #if os(Windows)
    private var appearanceObserver: NSObjectProtocol?
    public var appearance: NSAppearance? {
        didSet { updateAppearance(from: oldValue ?? NSApplication.shared.effectiveAppearance) }
    }
    public var effectiveAppearance: NSAppearance { appearance ?? NSApplication.shared.effectiveAppearance }

    private func updateAppearance(from previous: NSAppearance) {
        guard previous != effectiveAppearance else { return }
        platformHost?.updateDarkMode()
        contentView?.inheritedAppearanceChanged(from: previous)
    }
    #endif

    public weak var delegate: (any NSWindowDelegate)?
    public internal(set) weak var windowController: NSWindowController?
    open var isReleasedWhenClosed = true

    public struct StyleMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless: Self = []
        public static let titled = Self(rawValue: 1 << 0)
        public static let closable = Self(rawValue: 1 << 1)
        public static let miniaturizable = Self(rawValue: 1 << 2)
        public static let resizable = Self(rawValue: 1 << 3)
        public static let nonactivatingPanel = Self(rawValue: 1 << 7)
        public static let fullScreen = Self(rawValue: 1 << 14)
        public static let fullSizeContentView = Self(rawValue: 1 << 15)
    }

    public struct Level: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let normal = Self(rawValue: 0)
        public static let floating = Self(rawValue: 3)
    }

    open var level: Level = .normal {
        didSet { platformHost?.updateLevel() }
    }

    public struct CollectionBehavior: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let moveToActiveSpace = Self(rawValue: 1 << 1)
        public static let transient = Self(rawValue: 1 << 3)
        public static let ignoresCycle = Self(rawValue: 1 << 6)
        public static let fullScreenPrimary = Self(rawValue: 1 << 7)
        public static let fullScreenAuxiliary = Self(rawValue: 1 << 8)
    }

    open var collectionBehavior: CollectionBehavior = [] {
        didSet { if oldValue != collectionBehavior { platformHost?.updateCollectionBehavior() } }
    }

    public enum OrderingMode: Int {
        case below = -1, out = 0, above = 1
    }

    private weak var attachedParent: NSWindow?
    private var attachedWindows: [NSWindow] = []
    private var attachmentOrder: OrderingMode = .out
    private(set) var closingAttachment = false
    public internal(set) weak var sheetParent: NSWindow?
    public internal(set) var isSheet = false
    var activeSheetPresentation: WindowSheetPresentation?
    var pendingSheetPresentations: [WindowSheetPresentation] = []
    var sheetInputBlocks: WindowInputBlocks?
    var modalRelationshipParent: NSWindow? { attachedParent ?? sheetParent }

    open var parent: NSWindow? {
        get { sheetParent == nil ? attachedParent : nil }
        set {
            guard sheetParent == nil, newValue !== attachedParent else { return }
            if let newValue { newValue.addChildWindow(self, ordered: .above) }
            else { attachedParent?.removeChildWindow(self) }
        }
    }

    open var childWindows: [NSWindow]? {
        let children = attachedWindows.filter { $0.sheetParent !== self }
        return children.isEmpty ? nil : children
    }

    open func addChildWindow(_ child: NSWindow, ordered place: OrderingMode) {
        guard !closingAttachment, !child.closingAttachment, place != .out,
              child.sheetParent == nil || child.sheetParent === self else { return }
        var ancestor: NSWindow? = self
        while let current = ancestor {
            guard current !== child else { return }
            ancestor = current.modalRelationshipParent
        }
        if child.attachedParent !== self || child.attachmentOrder != place {
            child.attachedParent?.removeChildWindow(child)
            child.attachedParent = self
            child.attachmentOrder = place
            attachedWindows.append(child)
        }
        if nativeWindowHandle == nil {
            child.platformHost?.hide()
        } else {
            child.attachToPlatformParent()
            child.show(activate: false)
        }
        MainActor.assumeIsolated { NSApplication.shared.refreshWindowModality() }
    }

    open func removeChildWindow(_ child: NSWindow) {
        guard child.attachedParent === self else { return }
        attachedWindows.removeAll { $0 === child }
        child.attachedParent = nil
        child.attachmentOrder = .out
        if let handle = child.nativeWindowHandle {
            _ = craWindowSetAttachment(handle, nil, 0)
        }
        MainActor.assumeIsolated { NSApplication.shared.refreshWindowModality() }
    }

    func platformWindowReadyForAttachments() {
        attachToPlatformParent()
        for child in attachedWindows where child.attachedParent === self {
            child.attachToPlatformParent()
            child.show(activate: false)
        }
    }

    private func attachToPlatformParent() {
        if let child = nativeWindowHandle, let owner = attachedParent?.nativeWindowHandle {
            _ = craWindowSetAttachment(child, owner, Int32(attachmentOrder.rawValue))
        }
    }

    func closeWindowAttachments() {
        attachedParent?.removeChildWindow(self)
        for child in attachedWindows where child.attachedParent === self {
            removeChildWindow(child)
            child.close()
        }
    }

    func platformWindowClosed() {
        hostedFullscreenExitRequest = nil
        if styleMask.contains(.fullScreen) { styleMask.remove(.fullScreen) }
        frameAnimation = nil
        opacityAnimation = nil
        closingAttachment = true
        MainActor.assumeIsolated { endWindowModality() }
        closeWindowAttachments()
        closingAttachment = false
        if isReleasedWhenClosed {
            isReleasedWhenClosed = false
            NSApplication.shared.forgetWindow(self)
        }
    }

    public var minSize: NSSize = .zero {
        didSet { platformHost?.updateMinimumSize() }
    }
    open var contentMinSize: NSSize {
        get { minSize }
        set { minSize = newValue }
    }
    open var contentMaxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    open var acceptsMouseMovedEvents = false

    public enum TitlebarSeparatorStyle: Int, Sendable {
        case automatic = 0
        case none = 1
        case line = 2
        case shadow = 3
    }
    open var titlebarSeparatorStyle: TitlebarSeparatorStyle = .automatic

    public enum TabbingMode: Int, Sendable {
        case automatic = 0
        case preferred = 1
        case disallowed = 2
    }
    open var tabbingMode: TabbingMode = .automatic

    var minimumContentSize: NSSize {
        func points(_ value: CGFloat) -> CGFloat {
            let rounded = value.rounded(.up)
            guard rounded > 0, Int32(exactly: rounded) != nil else { return 0 }
            return rounded
        }
        return NSSize(width: points(minSize.width), height: points(minSize.height))
    }

    public private(set) var frame: NSRect
    public private(set) var backingScaleFactor: CGFloat = 1
    var frameAnimation: WindowAnimation?
    var fullscreenTransition = false
    var hostedFullscreenExitRequest: Bool?
    var opacityAnimation: WindowAnimation?
    open var backgroundColor: NSColor = .clear {
        didSet { if oldValue != backgroundColor { platformHost?.invalidate() } }
    }
    open var isOpaque = true {
        didSet { if oldValue != isOpaque { platformHost?.invalidate() } }
    }

    private var opacity: CGFloat = 1
    open var alphaValue: CGFloat {
        get { opacity }
        set {
            opacityAnimation = nil
            applyAnimatedOpacity(newValue)
        }
    }

    func applyAnimatedOpacity(_ value: CGFloat) {
        guard value.isFinite else { return }
        opacity = min(1, max(0, value))
        platformHost?.applyOpacity(opacity)
    }

    open var ignoresMouseEvents = false {
        didSet {
            if oldValue != ignoresMouseEvents { platformHost?.applyOpacity(alphaValue) }
        }
    }

    public private(set) var isVisible = false
    public struct OcclusionState: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let visible = Self(rawValue: 1 << 1)
    }

    public private(set) var occlusionState: OcclusionState = []

    public var isOnActiveSpace: Bool {
        if let handle = nativeWindowHandle {
            let placement = craWindowIsOnActiveDesktop(handle)
            if placement >= 0 { return placement != 0 }
        }
        // An unhosted window is shown on the current desktop or with its owner.
        return parent?.isOnActiveSpace ?? true
    }

    @MainActor func updateOcclusionState(visible: Bool) {
        let next: OcclusionState = visible ? .visible : []
        guard occlusionState != next else { return }
        occlusionState = next
        let notification = Notification(name: Self.didChangeOcclusionStateNotification, object: self)
        delegate?.windowDidChangeOcclusionState(notification)
        NotificationCenter.default.post(notification)
    }
    public private(set) var isKeyWindow = false
    #if os(Windows)
    private var reportedMiniaturized = false
    #endif
    #if os(Windows)
    var savedPlacementScreen: NSScreen?
    #endif
    var displayHandle: UnsafeMutableRawPointer? {
        didSet { if oldValue != displayHandle { updatePlatformPresentation() } }
    }
    public var nativeWindowHandle: UnsafeMutableRawPointer? { displayHandle }
    private struct PresentationObserver {
        let update: @MainActor () -> Void
        let focusedResponder: (@MainActor () -> NSResponder?)?
    }
    private var platformPresentationObservers: [Foundation.UUID: PresentationObserver] = [:]

    @MainActor
    public func addPlatformPresentationObserver(focusedResponder: (@MainActor () -> NSResponder?)? = nil,
                                                _ update: @escaping @MainActor () -> Void) -> Foundation.UUID {
        let id = Foundation.UUID()
        platformPresentationObservers[id] = PresentationObserver(update: update, focusedResponder: focusedResponder)
        return id
    }

    @MainActor
    public func removePlatformPresentationObserver(_ id: Foundation.UUID) {
        platformPresentationObservers.removeValue(forKey: id)
    }

    private func updatePlatformPresentation() {
        guard !platformPresentationObservers.isEmpty else { return }
        let observers = Array(platformPresentationObservers.values)
        MainActor.assumeIsolated {
            for observer in observers { observer.update() }
        }
    }
    public var styleMask: StyleMask {
        didSet {
            if let panel = self as? NSPanel { platformHost?.configure(panel: panel) }
            refreshCaption()
            platformHost?.updateShadow()
        }
    }

    public enum AnimationBehavior {
        case `default`, none
    }

    open var animationBehavior: AnimationBehavior = .default {
        didSet {
            if oldValue != animationBehavior { platformHost?.updateAnimationBehavior() }
        }
    }

    private var requestedShadow: Bool?
    open var hasShadow: Bool {
        get { requestedShadow ?? (styleMask.contains(.titled) || styleMask.contains(.resizable)) }
        set {
            requestedShadow = newValue
            platformHost?.updateShadow()
        }
    }

    open func invalidateShadow() { platformHost?.updateShadow(refresh: true) }

    public enum ButtonType: UInt32 {
        case closeButton, miniaturizeButton, zoomButton
    }

    private var captionButtons: [ButtonType: WindowsCaptionButton] = [:]
    var hiddenCaptionControls: UInt32 = 0
    var disabledCaptionControls: UInt32 = 0

    func supportsCaptionAction(_ type: ButtonType) -> Bool {
        let required: StyleMask
        switch type {
        case .closeButton: required = .closable
        case .miniaturizeButton: required = .miniaturizable
        case .zoomButton: required = .resizable
        }
        return styleMask.contains(required)
    }

    /// The standard button is backed by the HWND caption. Its geometry is
    /// relative to the client area, and it has no AppKit superview.
    open func standardWindowButton(_ button: ButtonType) -> NSButton? {
        guard styleMask.contains(.titled), supportsCaptionAction(button) else { return nil }
        if let existing = captionButtons[button] {
            existing.refreshFrame()
            return existing
        }
        let native = WindowsCaptionButton(window: self, type: button)
        captionButtons[button] = native
        return native
    }

    @MainActor open func toggleFullScreen(_ sender: Any?) { performFullscreenToggle() }

    @MainActor open override func acceptsAction(named name: String) -> Bool {
        name == "toggleFullScreen:" ? canToggleFullScreen : super.acceptsAction(named: name)
    }

    @MainActor open override func performAction(named name: String, sender: AnyObject?) -> Bool {
        guard name == "toggleFullScreen:" else { return super.performAction(named: name, sender: sender) }
        guard canToggleFullScreen else { return false }
        toggleFullScreen(sender)
        return true
    }

    open func performClose(_ sender: Any?) { performNativeCaptionAction(.closeButton) }
    open func performMiniaturize(_ sender: Any?) { performNativeCaptionAction(.miniaturizeButton) }
    open func performZoom(_ sender: Any?) { performNativeCaptionAction(.zoomButton) }

    open func miniaturize(_ sender: Any?) { performMiniaturize(sender) }
    open func deminiaturize(_ sender: Any?) {
        #if os(Windows)
        if let handle = nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) {
            _ = ShowWindow(handle, SW_RESTORE)
        }
        #endif
    }
    open func zoom(_ sender: Any?) { performZoom(sender) }

    open func layoutIfNeeded() { contentView?.layoutSubtreeIfNeeded() }
    open func display() {
        contentView?.layoutSubtreeIfNeeded()
        platformHost?.invalidate()
    }
    open func displayIfNeeded() { contentView?.layoutSubtreeIfNeeded() }
    open func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    open func contentRect(forFrameRect frameRect: NSRect) -> NSRect { NSRect(origin: .zero, size: frameRect.size) }
    open func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.2 }

    @MainActor open func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?,
                                   inMode mode: RunLoop.Mode, dequeue deqFlag: Bool) -> NSEvent? { nil }

    private func performNativeCaptionAction(_ button: ButtonType) {
        guard let nativeWindowHandle else { return }
        craWindowPerformCaptionAction(nativeWindowHandle, button.rawValue)
    }
    open var hidesOnDeactivate = false {
        didSet {
            guard let platformHost else { return }
            MainActor.assumeIsolated { platformHost.updateWindowActivation(NSApplication.shared.isActive) }
        }
    }
    public var isMovable = true
    open var isMovableByWindowBackground = false {
        didSet { platformHost?.updateBackgroundDragging() }
    }
    public enum TitleVisibility { case visible, hidden }
    open var titleVisibility: TitleVisibility = .visible {
        didSet { if oldValue != titleVisibility { refreshCaption() } }
    }
    open var titlebarAppearsTransparent = false {
        didSet { if oldValue != titlebarAppearsTransparent { refreshCaption() } }
    }

    private func refreshCaption() {
        platformHost?.updateCaption()
        sizeContentView()
    }

    var captionContentInset: CGFloat {
        guard let hwnd = nativeWindowHandle else { return 0 }
        let dpi = UInt32((backingScaleFactor * 96).rounded())
        return CGFloat(craWindowCaptionHeight(hwnd, dpi)) / backingScaleFactor
    }

    open var contentLayoutRect: NSRect {
        NSRect(x: 0, y: 0, width: frame.width, height: max(0, frame.height - captionContentInset))
    }

    public var title = "" {
        didSet { platformHost?.setTitle(title) }
    }
    // The HWND owns its PlatformWindow until destruction. A weak reference here avoids
    // a cycle and lets manually hosted windows use the same ordering methods.
    weak var platformHost: PlatformWindow?
    public var onInvalidate: ((NSRect) -> Void)?
    private var content: NSView?
    private var hostedContentController: NSViewController?
    private weak var keyboardView: NSView?
    private var editUndo: UndoManager?
    @MainActor open var undoManager: UndoManager? {
        if let editUndo { return editUndo }
        let manager = UndoManager()
        editUndo = manager
        return manager
    }

    private var changingKeyboardView = false
    private weak var pressedView: NSView?
    private struct PointerTap {
        weak var view: NSView?
        let point: NSPoint
        let count: Int

        func contains(_ next: NSPoint) -> Bool {
            abs(next.x - point.x) <= 5 && abs(next.y - point.y) <= 5
        }
    }
    private var pointerTap: PointerTap?
    private var hostedDrag: HostedDragSession?
    private final class SecondaryPress {
        weak var view: NSView?
        init(view: NSView) { self.view = view }
    }
    private var secondaryPresses: [Int: SecondaryPress] = [:]
    private var heldCursor: NSCursor?
    private var lastPoint: NSPoint?
    private var entered: [NSTrackingArea] = []

    public override convenience init() { self.init(contentRect: .zero, styleMask: [], backing: .buffered, defer: false) }

    public convenience init(contentViewController: NSViewController) {
        let contentRect = NSRect(origin: .zero, size: contentViewController.view.frame.size)
        self.init(contentRect: contentRect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                  backing: .buffered, defer: false)
        self.contentViewController = contentViewController
    }

    public init(contentRect: NSRect, styleMask: StyleMask, backing: NSBackingStoreType, defer flag: Bool) {
        frame = contentRect
        self.styleMask = styleMask
        super.init()
        NSApplication.shared.rememberWindow(self)
        #if os(Windows)
        appearanceObserver = NotificationCenter.default.addObserver(forName: NSApplication.appearanceDidChangeNotification,
                                                                    object: NSApplication.shared, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.appearance == nil, let old = note.userInfo?["previousAppearance"] as? NSAppearance else { return }
                self.updateAppearance(from: old)
            }
        }
        #endif
        contentView = NSView(frame: NSRect(origin: .zero, size: contentRect.size))
    }

    deinit {
        #if os(Windows)
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
        #endif
    }

    open var canBecomeKey: Bool { styleMask.contains(.titled) || styleMask.contains(.resizable) }
    open var canBecomeMain: Bool { styleMask.contains(.titled) || styleMask.contains(.resizable) }

    @MainActor public var isMainWindow: Bool { NSApp.mainWindow === self }

    @MainActor open func makeMain() {
        guard canBecomeMain, isVisible, !isMiniaturized else { return }
        NSApp.setMainWindow(self)
    }

    open func makeKey() {
        guard canBecomeKey, attachmentOrder != .below else { return }
        if let handle = nativeWindowHandle { _ = craActivateApplicationWindow(handle) }
    }

    open func resignKey() {}

    open func makeKeyAndOrderFront(_ sender: Any?) { show(activate: canBecomeKey) }

    open func orderFront(_ sender: Any?) { show(activate: false) }
    open func orderFrontRegardless() { orderFront(nil) }

    open func order(_ place: OrderingMode, relativeTo otherWin: Int) {
        if place != .out, let handle = nativeWindowHandle,
           let other = UnsafeMutableRawPointer(bitPattern: otherWin),
           craWindowOrderRelative(handle, other, Int32(place.rawValue)) != 0 { return }
        switch place {
        case .out: orderOut(nil)
        case .above: orderFront(nil)
        case .below: orderBack(nil)
        }
    }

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

    open func isAccessibilityElement() -> Bool { accessibilityElementOverride ?? true }
    open func isAccessibilityHidden() -> Bool { !isVisible }
    open func accessibilityRole() -> NSAccessibility.Role? { accessibilityRoleOverride ?? .window }
    open func accessibilitySubrole() -> NSAccessibility.Subrole? {
        accessibilitySubroleOverride ?? (styleMask.contains(.titled) ? .standardWindow : .unknown)
    }
    open func accessibilityRoleDescription() -> String? { accessibilityRoleDescriptionOverride }
    open func accessibilityTitle() -> String? { accessibilityTitleOverride ?? title }
    open func accessibilityLabel() -> String? { accessibilityLabelOverride ?? title }
    open func accessibilityHelp() -> String? { accessibilityHelpOverride }
    open func accessibilityValue() -> Any? { accessibilityValueOverride }
    open func accessibilityIdentifier() -> String { accessibilityIdentifierOverride ?? "" }
    open func accessibilityChildren() -> [Any]? {
        if let accessibilityChildrenOverride { return accessibilityChildrenOverride }
        return contentView.map { [$0] }
    }
    open func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { accessibilityCustomActionsOverride }
    open func accessibilityCloseButton() -> Any? { standardWindowButton(.closeButton) }
    open func accessibilityMinimizeButton() -> Any? { standardWindowButton(.miniaturizeButton) }
    open func accessibilityFrame() -> NSRect { frame }
    open func isAccessibilityEnabled() -> Bool { accessibilityEnabledOverride ?? true }
    open func isAccessibilitySelected() -> Bool { accessibilitySelected }
    open func isAccessibilityExpanded() -> Bool { accessibilityExpanded }
    open func setAccessibilityElement(_ value: Bool) { accessibilityElementOverride = value }
    open func setAccessibilityRole(_ role: NSAccessibility.Role?) { accessibilityRoleOverride = role }
    open func setAccessibilitySubrole(_ subrole: NSAccessibility.Subrole?) { accessibilitySubroleOverride = subrole }
    open func setAccessibilityRoleDescription(_ description: String?) { accessibilityRoleDescriptionOverride = description }
    open func setAccessibilityTitle(_ title: String?) { accessibilityTitleOverride = title }
    open func setAccessibilityLabel(_ label: String?) { accessibilityLabelOverride = label }
    open func setAccessibilityHelp(_ help: String?) { accessibilityHelpOverride = help }
    open func setAccessibilityValue(_ value: Any?) { accessibilityValueOverride = value }
    open func setAccessibilityIdentifier(_ identifier: String?) { accessibilityIdentifierOverride = identifier }
    open func setAccessibilityChildren(_ children: [Any]?) { accessibilityChildrenOverride = children }
    open func setAccessibilityCustomActions(_ actions: [NSAccessibilityCustomAction]?) { accessibilityCustomActionsOverride = actions }
    open func setAccessibilityEnabled(_ enabled: Bool) { accessibilityEnabledOverride = enabled }
    open func setAccessibilitySelected(_ selected: Bool) { accessibilitySelected = selected }
    open func setAccessibilityExpanded(_ expanded: Bool) { accessibilityExpanded = expanded }
    open func accessibilityPerformPress() -> Bool { false }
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
        case .position: return frame.origin
        case .size: return frame.size
        case .frame: return frame
        case .hidden: return isAccessibilityHidden()
        case .closeButton: return accessibilityCloseButton()
        case .minimizeButton: return accessibilityMinimizeButton()
        default: return nil
        }
    }

    open func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool {
        switch attribute {
        case .position: return isMovable
        case .size: return styleMask.contains(.resizable)
        default: return false
        }
    }

    open func orderBack(_ sender: Any?) {
        guard !closingAttachment, attachedParent == nil || attachedParent?.nativeWindowHandle != nil else { return }
        (platformHost ?? PlatformWindow(window: self)).showAtBack(title: title, contentFrame: frame)
    }

    public struct NumberListOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let allApplications = Self(rawValue: 1 << 0)
        public static let allSpaces = Self(rawValue: 1 << 4)
    }

    @MainActor public static func windowNumbers(options: NumberListOptions) -> [NSNumber]? {
        var result: [NSNumber] = []
        let ok = withUnsafeMutablePointer(to: &result) { output in
            craVisitVisibleWindowNumbers(UInt32(truncatingIfNeeded: options.rawValue), { context, handle, _ in
                guard let context, let handle else { return }
                context.assumingMemoryBound(to: [NSNumber].self).pointee.append(NSNumber(value: Int(bitPattern: handle)))
            }, output)
        }
        return ok != 0 ? result : nil
    }

    open func orderOut(_ sender: Any?) {
        if let sheetParent {
            MainActor.assumeIsolated { sheetParent.endSheet(self, returnCode: .cancel) }
            return
        }
        attachedParent?.removeChildWindow(self)
        platformHost?.hide()
    }

    open func close() {
        if let platformHost { platformHost.close() }
        else { platformWindowClosed() }
    }

    private func show(activate: Bool) {
        guard !closingAttachment, attachedParent == nil || attachedParent?.nativeWindowHandle != nil else { return }
        if let platformHost {
            platformHost.orderFront(activate: activate)
        } else {
            _ = PlatformWindow(window: self).open(title: title, contentFrame: frame, activate: activate)
        }
        if activate, isVisible, let attachedSheet { attachedSheet.makeKeyAndOrderFront(nil) }
    }

    public var contentViewController: NSViewController? {
        get { hostedContentController }
        set {
            hostedContentController = newValue
            contentView = newValue?.view
        }
    }

    public var contentView: NSView? {
        get { content }
        set {
            guard newValue !== content else { return }
            if let caption = newValue as? WindowsCaptionButton {
                caption.reportUnsupportedLayout()
                return
            }
            resetPointer()
            content?.attach(to: nil)
            newValue?.removeFromSuperview()
            if let newValue, let previous = newValue.window, previous !== self { previous.contentView = nil }
            content = newValue
            keyViewOrder = nil
            content?.attach(to: self)
            if !frame.isEmpty { sizeContentView() }
            invalidateContents(NSRect(origin: .zero, size: frame.size))
        }
    }

    func detachContent(_ view: NSView) {
        guard view === content else { return }
        resetPointer()
        content = nil
        hostedContentController = nil
        invalidateContents(NSRect(origin: .zero, size: frame.size))
    }

    /// The platform passes client geometry in logical points, with a lower-left origin in screen space.
    public func updatePlatformGeometry(contentFrameInScreen: NSRect, backingScaleFactor: CGFloat) {
        let previousFrame = frame
        let oldSize = frame.size
        let oldScale = self.backingScaleFactor
        frame = contentFrameInScreen
        self.backingScaleFactor = backingScaleFactor.isFinite && backingScaleFactor > 0 ? backingScaleFactor : 1
        if oldSize != frame.size || oldScale != self.backingScaleFactor { sizeContentView() }
        if oldScale != self.backingScaleFactor { content?.notifyBackingPropertiesChanged() }
        if previousFrame != frame || oldScale != self.backingScaleFactor { updatePlatformPresentation() }
        if oldSize != frame.size || oldScale != self.backingScaleFactor {
            invalidateContents(NSRect(origin: .zero, size: frame.size))
        }
    }

    @MainActor
    func notifyFrameChange(from previous: NSRect) {
        guard frame != previous else { return }
        // AppKit reports a resize alone when size and origin both change.
        let resized = frame.size != previous.size
        let notification = Notification(name: resized ? Self.didResizeNotification : Self.didMoveNotification,
                                        object: self)
        if resized { delegate?.windowDidResize(notification) }
        else { delegate?.windowDidMove(notification) }
        NotificationCenter.default.post(notification)
    }

    public func updatePlatformState(isVisible: Bool, isKeyWindow: Bool) {
        let keyChanged = self.isKeyWindow != isKeyWindow
        let visibilityChanged = self.isVisible != isVisible
        let lostInput = (self.isKeyWindow && !isKeyWindow) || (self.isVisible && !isVisible)
        self.isVisible = isVisible
        self.isKeyWindow = isKeyWindow
        if lostInput { resetPointer() }
        if visibilityChanged { updatePlatformPresentation() }
        #if os(Windows)
        if nativeWindowHandle == nil {
            reportedMiniaturized = false
        } else {
            let minimized = isMiniaturized
            if minimized != reportedMiniaturized {
                reportedMiniaturized = minimized
                let name = minimized ? Self.didMiniaturizeNotification : Self.didDeminiaturizeNotification
                NotificationCenter.default.post(name: name, object: self)
            }
        }
        #endif
        #if os(Windows)
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            if isVisible, isKeyWindow, canBecomeMain, keyChanged { app.setMainWindow(self) }
            else if app.lastMainWindow === self && (!isVisible || isMiniaturized) { app.setMainWindow(app.mainWindow) }
        }
        #endif
        if keyChanged {
            invalidateContents(NSRect(origin: .zero, size: frame.size))
            let name = isKeyWindow ? Self.didBecomeKeyNotification : Self.didResignKeyNotification
            let notification = Notification(name: name, object: self)
            if let delegate {
                MainActor.assumeIsolated {
                    if isKeyWindow { delegate.windowDidBecomeKey(notification) }
                    else { delegate.windowDidResignKey(notification) }
                }
            }
            NotificationCenter.default.post(notification)
        }
    }

    func shouldClose() -> Bool {
        guard let delegate else { return true }
        return MainActor.assumeIsolated { delegate.windowShouldClose(self) }
    }

    func notifyWillClose() {
        closingAttachment = true
        let notification = Notification(name: Self.willCloseNotification, object: self)
        if let delegate { MainActor.assumeIsolated { delegate.windowWillClose(notification) } }
        NotificationCenter.default.post(notification)
        MainActor.assumeIsolated { endWindowModality() }
        closeWindowAttachments()
    }

    private var lastContentSafeTop: CGFloat = 0

    private func sizeContentView() {
        let extendsIntoCaption = styleMask.contains(.fullSizeContentView)
        content?.frame = extendsIntoCaption ? NSRect(origin: .zero, size: frame.size) : contentLayoutRect
        let safeTop = extendsIntoCaption ? captionContentInset : 0
        if safeTop != lastContentSafeTop {
            lastContentSafeTop = safeTop
            content?.invalidateSafeAreaLayout()
        }
    }

    public func convertPoint(toScreen point: NSPoint) -> NSPoint {
        NSPoint(x: point.x + frame.minX, y: point.y + frame.minY)
    }

    public func convertPoint(fromScreen point: NSPoint) -> NSPoint {
        NSPoint(x: point.x - frame.minX, y: point.y - frame.minY)
    }

    public func convertToScreen(_ rect: NSRect) -> NSRect {
        NSRect(origin: convertPoint(toScreen: rect.origin), size: rect.size)
    }

    public func convertFromScreen(_ rect: NSRect) -> NSRect {
        NSRect(origin: convertPoint(fromScreen: rect.origin), size: rect.size)
    }

    @MainActor open var firstResponder: NSResponder? {
        // A renderer can take focus directly through its own child HWND.
        for observer in platformPresentationObservers.values {
            if let responder = observer.focusedResponder?() { return responder }
        }
        guard let keyboardView, keyboardView.window === self,
              !keyboardView.isHiddenOrHasHiddenAncestor else { return self }
        if let field = keyboardView as? NSTextField, let editor = field.currentEditor() { return editor }
        return keyboardView
    }

    public weak var initialFirstResponder: NSView?

    @MainActor var firstResponderOnInitialActivation: NSResponder? { initialFirstResponder }

    @MainActor func focusInitialFirstResponder() {
        guard isKeyWindow, keyboardView == nil, let initial = firstResponderOnInitialActivation else { return }
        _ = makeFirstResponder(initial)
    }

    @MainActor @discardableResult
    open func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        var view: NSView?
        if let responder, responder !== self {
            guard let candidate = (responder as? NSTextView)?.field ?? responder as? NSView,
                  candidate.window === self,
                  !candidate.isHiddenOrHasHiddenAncestor, candidate.acceptsFirstResponder else { return false }
            view = candidate
        }
        guard !changingKeyboardView else { return false }
        if keyboardView !== view {
            changingKeyboardView = true
            defer {
                changingKeyboardView = false
                platformHost?.invalidateAccessibility()
            }
            let previous = keyboardView
            guard previous?.resignFirstResponder() != false else { return false }
            keyboardView = nil
            if let view {
                guard view.window === self, view.becomeFirstResponder(), view.window === self else {
                    if let previous, previous.window === self, previous.becomeFirstResponder() {
                        keyboardView = previous
                    }
                    return false
                }
            }
            keyboardView = view
        }
        if let text = view as? NSTextField, text.focusPlatformEditor() { return true }
        if view != nil { platformHost?.focusKeyboard() }
        return true
    }

    @MainActor func clearResponder(leaving view: NSView) {
        guard let focused = keyboardView, focused.isDescendant(of: view) else { return }
        keyboardView = nil
        if !changingKeyboardView { _ = focused.resignFirstResponder() }
        platformHost?.invalidateAccessibility()
    }

    @MainActor open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let content, !content.isHidden else { return false }
        return content.performKeyEquivalent(with: event)
    }

    @MainActor private func routeKey(_ event: NSEvent, native: Bool) -> Bool {
        clearHelp()
        switch event.type {
        case .keyDown:
            if performKeyEquivalent(with: event) || platformHost?.performWindowMenuEquivalent(event, native: native) == true {
                return true
            }
            (firstResponder ?? self).keyDown(with: event)
        case .keyUp: (firstResponder ?? self).keyUp(with: event)
        case .flagsChanged: (firstResponder ?? self).flagsChanged(with: event)
        default: break
        }
        return false
    }

    public var autorecalculatesKeyViewLoop = true
    private final class KeyView {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }
    private var keyViewOrder: [KeyView]?

    @MainActor public func recalculateKeyViewLoop() {
        var views: [NSView] = []
        content?.appendKeyViews(to: &views)
        keyViewOrder = views.map(KeyView.init)
    }

    @MainActor public func selectNextKeyView(_ sender: Any?) { moveKeyView(backward: false) }
    @MainActor public func selectPreviousKeyView(_ sender: Any?) { moveKeyView(backward: true) }

    @MainActor @discardableResult func moveKeyView(backward: Bool) -> Bool {
        if autorecalculatesKeyViewLoop || keyViewOrder == nil { recalculateKeyViewLoop() }
        guard let order = keyViewOrder?.compactMap(\.view), !order.isEmpty else { return false }
        let views = backward ? Array(order.reversed()) : order
        let current = views.firstIndex { $0 === keyboardView }
        for step in 1...views.count {
            let candidate = views[((current ?? -1) + step) % views.count]
            guard candidate !== keyboardView else { return true }
            if makeFirstResponder(candidate) { return true }
        }
        return false
    }

    @MainActor open override func keyDown(with event: NSEvent) {
        let shortcuts = event.modifierFlags.intersection([.command, .control, .option])
        guard shortcuts.isEmpty else { return super.keyDown(with: event) }
        if event.keyCode == 53 {
            (firstResponder ?? self).cancelOperation(self)
        } else if event.keyCode == 48 {
            _ = moveKeyView(backward: event.modifierFlags.contains(.shift))
        } else {
            super.keyDown(with: event)
        }
    }

    public func invalidateCursorRects(for view: NSView) {
        view.invalidateCursorGeometry()
    }

    func invalidateContents(_ rect: NSRect) {
        if !rect.isEmpty { onInvalidate?(rect) }
    }

    @MainActor func scrollAtPointer(_ event: NSEvent) {
        clearHelp()
        guard isVisible else { return }
        content?.layoutSubtreeIfNeeded()
        if let hit = content?.hitTest(event.locationInWindow) { hit.scrollWheel(with: event) }
    }

    public func cursor(at pointInWindow: NSPoint) -> NSCursor {
        content?.layoutSubtreeIfNeeded()
        var view = content?.hitTest(pointInWindow)
        while let candidate = view {
            if let cursor = candidate.cursorForPoint(pointInWindow) { return cursor }
            view = candidate.superview
        }
        return .arrow
    }

    @MainActor
    func panelNeedsKey(at point: NSPoint) -> Bool {
        guard canBecomeKey, self is NSPanel else { return false }
        content?.layoutSubtreeIfNeeded()
        var hit = content?.hitTest(point)
        while let view = hit {
            if view.needsPanelToBecomeKey { return true }
            hit = view.superview
        }
        return false
    }

    @MainActor @discardableResult
    public func dispatchPointer(_ type: NSEvent.EventType, at pointInWindow: NSPoint, clickCount: Int = 1,
                                modifiers: NSEvent.ModifierFlags = [],
                                timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime, buttonNumber: Int? = nil) -> NSCursor {
        let previous = lastPoint ?? pointInWindow
        let delta = NSPoint(x: pointInWindow.x - previous.x, y: pointInWindow.y - previous.y)
        let incoming = NSEvent(type: type, window: self, at: pointInWindow, delta: delta,
                               clickCount: clickCount, modifiers: modifiers, timestamp: timestamp, buttonNumber: buttonNumber)
        return dispatchEvent(incoming).cursor ?? heldCursor ?? cursor(at: pointInWindow)
    }

    struct EventResult {
        var handled = false
        var cursor: NSCursor?
    }

    @MainActor private final class EventDelivery {
        let event: NSEvent
        let nativeKey: Bool
        var result: EventResult?

        init(event: NSEvent, nativeKey: Bool) {
            self.event = event
            self.nativeKey = nativeKey
        }
    }
    @MainActor private var eventDelivery: EventDelivery?

    /// Application and native host delivery first run local monitors, then let
    /// the window subclass decide whether the event reaches its responders.
    @MainActor func dispatchEvent(_ incoming: NSEvent, nativeKey: Bool = false) -> EventResult {
        let filtered = incoming.type == .mouseExited ? incoming : NSEvent.filterLocal(incoming)
        let event = filtered.flatMap { $0.window === self ? $0 : nil }
        clearUnroutedRelease(incoming, deliveredAs: event)
        guard let event else { return EventResult(handled: filtered == nil) }
        let previous = eventDelivery
        let delivery = EventDelivery(event: event, nativeKey: nativeKey)
        eventDelivery = delivery
        defer { eventDelivery = previous }
        NSApplication.shared.withCurrentEvent(event) { sendEvent(event) }
        if let result = delivery.result { return result }
        clearUnroutedRelease(event, deliveredAs: nil)
        return EventResult(handled: true)
    }

    @MainActor open func sendEvent(_ event: NSEvent) {
        guard event.window == nil || event.window === self else { return }
        let delivery = eventDelivery?.event === event ? eventDelivery : nil
        let result = NSApplication.shared.withCurrentEvent(event) {
            switch event.type {
            case .keyDown, .keyUp, .flagsChanged:
                return EventResult(handled: routeKey(event, native: delivery?.nativeKey == true))
            case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                 .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .cursorUpdate:
                lastPoint = event.locationInWindow
                return EventResult(cursor: routePointer(event))
            case .scrollWheel: platformHost?.dispatchScroll(event)
            case .mouseExited:
                resetPointer()
                return EventResult(cursor: .arrow)
            case .magnify:
                content?.hitTest(event.locationInWindow)?.magnify(with: event)
            case .mouseEntered, .swipe: break
            }
            return EventResult()
        }
        delivery?.result = result
    }

    @MainActor private func clearUnroutedRelease(_ incoming: NSEvent, deliveredAs event: NSEvent?) {
        if incoming.type == .leftMouseUp && event?.type != .leftMouseUp {
            let drag = hostedDrag
            hostedDrag = nil
            drag?.finish()
            pressedView?.cancelPointerTracking()
            pointerTap = nil
            pressedView = nil
            heldCursor = nil
        }
        if [.rightMouseUp, .otherMouseUp].contains(incoming.type),
           event?.type != incoming.type || event?.buttonNumber != incoming.buttonNumber {
            secondaryPresses.removeValue(forKey: incoming.buttonNumber)
        }
    }

    private weak var helpView: NSView?
    private var helpText: String?
    private var helpRequest: DispatchWorkItem?
    private var helpPopup: UnsafeMutableRawPointer?

    @MainActor private func updateHelp(at point: NSPoint) {
        let view = content?.helpView(at: point)
        let text = view?.toolTip
        guard view !== helpView || text != helpText else { return }
        clearHelp()
        guard let view, let text else { return }
        helpView = view
        helpText = text
        let request = DispatchWorkItem { [weak self, weak view] in
            MainActor.assumeIsolated {
                guard let self, let view, let point = self.lastPoint,
                      self.helpView === view, self.content?.helpView(at: point) === view,
                      view.toolTip == text, let handle = self.displayHandle else { return }
                let wide = Array(text.utf16) + [0]
                self.helpPopup = wide.withUnsafeBufferPointer { craShowHelp(handle, $0.baseAddress) }
            }
        }
        helpRequest = request
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500), execute: request)
    }

    private func clearHelp() {
        helpRequest?.cancel()
        helpRequest = nil
        craHideHelp(helpPopup)
        helpPopup = nil
        helpView = nil
        helpText = nil
    }

    @MainActor private func routePointer(_ event: NSEvent) -> NSCursor {
        let point = event.locationInWindow
        content?.layoutSubtreeIfNeeded()
        let hit = content?.hitTest(point)
        if event.type == .mouseMoved { updateHelp(at: point) }
        else if event.type != .cursorUpdate { clearHelp() }
        let cursor = cursor(at: point)
        (heldCursor ?? cursor).set()
        refreshTracking(at: point, modifiers: event.modifierFlags,
                        dragging: [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(event.type))
        switch event.type {
        case .leftMouseDown:
            let previousDrag = hostedDrag
            hostedDrag = nil
            previousDrag?.finish()
            pointerTap = nil
            if let hit, isKeyWindow || self is NSPanel || hit.acceptsFirstMouse(for: event) {
                pressedView = hit
                if let target = tapTarget(for: hit) {
                    pointerTap = PointerTap(view: target, point: point, count: event.clickCount)
                }
                heldCursor = cursor
                if (isKeyWindow || !(self is NSPanel)) && hit.acceptsFirstResponder {
                    _ = makeFirstResponder(hit)
                }
                if let target = dragTarget(for: hit, at: point), let action = target.hostedDrag {
                    hostedDrag = HostedDragSession(view: target, action: action, event: event, window: self)
                }
                if !updateHostedDrag(with: event) { hit.mouseDown(with: event) }
            }
        case .leftMouseDragged:
            if pointerTap?.contains(point) == false { pointerTap = nil }
            if !updateHostedDrag(with: event) { pressedView?.mouseDragged(with: event) }
        case .leftMouseUp:
            let pressed = pressedView
            let tap = pointerTap
            let drag = hostedDrag
            hostedDrag = nil
            pressedView = nil
            pointerTap = nil
            heldCursor = nil
            if let drag, drag.hasRecognized {
                drag.finish(at: event)
            } else {
                pressed?.mouseUp(with: event)
                if let tap, let target = tap.view, let hit, tap.contains(point),
                   target.window === self, hit.window === self, tapTarget(for: hit) === target {
                    target.hostedTap?(tap.count)
                }
            }
            self.cursor(at: point).set()
        case .rightMouseDown, .otherMouseDown:
            secondaryPresses[event.buttonNumber] = hit.map { SecondaryPress(view: $0) }
            if event.type == .rightMouseDown { hit?.rightMouseDown(with: event) }
            else { hit?.otherMouseDown(with: event) }
        case .rightMouseUp, .otherMouseUp:
            let press = secondaryPresses.removeValue(forKey: event.buttonNumber)
            let target = press == nil ? hit : press?.view
            if let target, target.window === self {
                if event.type == .rightMouseUp { target.rightMouseUp(with: event) }
                else { target.otherMouseUp(with: event) }
            }
        case .rightMouseDragged, .otherMouseDragged:
            if let target = secondaryPresses[event.buttonNumber]?.view, target.window === self {
                if event.type == .rightMouseDragged { target.rightMouseDragged(with: event) }
                else { target.otherMouseDragged(with: event) }
            }
        case .mouseMoved:
            let areas = entered.filter { $0.options.contains(.mouseMoved) && $0.owner is NSResponder }
            if areas.isEmpty {
                hit?.mouseMoved(with: event)
            } else {
                for area in areas {
                    let move = NSEvent(type: .mouseMoved, window: self, at: point,
                                       delta: NSPoint(x: event.deltaX, y: event.deltaY), clickCount: event.clickCount,
                                       modifiers: event.modifierFlags,
                                       timestamp: event.timestamp, eventNumber: event.eventNumber, trackingArea: area)
                    (area.owner as? NSResponder)?.mouseMoved(with: move)
                }
            }
        case .cursorUpdate:
            hit?.cursorUpdate(with: event)
        case .mouseEntered, .mouseExited, .scrollWheel, .keyDown, .keyUp, .flagsChanged, .magnify, .swipe:
            break
        }
        return heldCursor ?? NSCursor.current
    }

    @MainActor private func updateHostedDrag(with event: NSEvent) -> Bool {
        guard let drag = hostedDrag else { return false }
        guard drag.isReady(for: event, in: self) else { return drag.hasRecognized }
        if !drag.hasRecognized {
            pointerTap = nil
            pressedView?.cancelPointerTracking()
        }
        drag.update(event)
        return true
    }

    @MainActor func canMoveWindow(forHit hit: NSView, at point: NSPoint) -> Bool {
        guard hit.mouseDownCanMoveWindow, hit.hostedContextMenu == nil, hit.menu == nil else { return false }
        return tapTarget(for: hit) == nil && dragTarget(for: hit, at: point) == nil
    }

    @MainActor private func dragTarget(for hit: NSView, at point: NSPoint) -> NSView? {
        var view: NSView? = hit
        while let candidate = view {
            if candidate.hostedDrag != nil { return candidate }
            if candidate is NSControl && candidate.acceptsFirstResponder { return nil }
            if let background = candidate.hostedBackgroundDragView, background.hostedDrag != nil,
               background.hitTest(candidate.convert(point, from: nil)) != nil { return background }
            view = candidate.superview
        }
        return nil
    }

    @MainActor private func tapTarget(for hit: NSView) -> NSView? {
        var view: NSView? = hit
        while let candidate = view {
            if candidate.hostedTap != nil { return candidate }
            if candidate is NSControl && candidate.acceptsFirstResponder { return nil }
            view = candidate.superview
        }
        return nil
    }

    func cancelSecondaryPointer() { secondaryPresses.removeAll() }

    public func resetPointer() {
        clearHelp()
        let point = lastPoint ?? .zero
        let pressed = pressedView
        let drag = hostedDrag
        hostedDrag = nil
        pressedView = nil
        pointerTap = nil
        cancelSecondaryPointer()
        heldCursor = nil
        lastPoint = nil
        let exited = entered
        entered.removeAll()
        for area in exited where area.options.contains(.mouseEnteredAndExited) {
            (area.owner as? NSResponder)?.mouseExited(with: NSEvent(type: .mouseExited, window: self, at: point, trackingArea: area))
        }
        if let drag, MainActor.assumeIsolated({ drag.hasRecognized }) {
            MainActor.assumeIsolated { drag.finish() }
        } else { pressed?.mouseUp(with: NSEvent(type: .leftMouseUp, window: self, at: point, phase: .cancelled)) }
        NSCursor.arrow.set()
    }

    private func refreshTracking(at point: NSPoint, modifiers: NSEvent.ModifierFlags, dragging: Bool) {
        var now: [NSTrackingArea] = []
        content?.collectTrackingAreas(at: point, key: isKeyWindow, into: &now)
        if dragging {
            now = now.filter { area in
                area.options.contains(.enabledDuringMouseDrag) || entered.contains { $0 === area }
            }
        }
        let old = entered
        entered = now
        for area in old where !now.contains(where: { $0 === area }) {
            if area.options.contains(.mouseEnteredAndExited) {
                (area.owner as? NSResponder)?.mouseExited(with: NSEvent(type: .mouseExited, window: self, at: point, modifiers: modifiers, trackingArea: area))
            }
        }
        for area in now where !old.contains(where: { $0 === area }) {
            if area.options.contains(.mouseEnteredAndExited) {
                (area.owner as? NSResponder)?.mouseEntered(with: NSEvent(type: .mouseEntered, window: self, at: point, modifiers: modifiers, trackingArea: area))
            }
        }
        for area in now where area.options.contains(.cursorUpdate) {
            (area.owner as? NSView)?.cursorUpdate(with: NSEvent(type: .cursorUpdate, window: self, at: point, modifiers: modifiers, trackingArea: area))
        }
    }

    /// The painter receives back-to-front layers in logical window coordinates.
    public func renderLayers(_ draw: (NSViewLayerSnapshot) -> Void) {
        render(draw)
    }

    #if os(Windows)
    func prepareForPlatformPaint() {
        layoutIfNeeded()
        updatePlatformPresentation()
    }

    func renderLayers(in dc: UnsafeMutableRawPointer, damage: NSRect, windowHeight: CGFloat, scale: CGFloat,
                      materials: @escaping (NSView, NSRect, NSRect, CGFloat) -> Void,
                      _ draw: (NSViewLayerSnapshot) -> Void) {
        // Material eligibility belongs to the whole window. Only raster work
        // is limited to damage, so a disjoint repaint cannot turn off DWM.
        render(draw, preparesViews: false, backing: { view, clip, opacity in
            NSGraphicsContext.paintBacking(view, in: dc, clip: clip.intersection(damage), opacity: opacity, windowHeight: windowHeight, scale: scale)
        }, views: { view, clip, opacity in
            NSGraphicsContext.paint(view, in: dc, clip: clip.intersection(damage), opacity: opacity, windowHeight: windowHeight, scale: scale)
        }, materials: materials, shadows: { view, clip, opacity in
            NSGraphicsContext.paintShadow(of: view, in: dc, clip: clip.intersection(damage), opacity: opacity, windowHeight: windowHeight, scale: scale)
        }, bitmapEffects: { view, effect, clip, opacity in
            NSGraphicsContext.paintViewBitmapEffect(view, effect: effect, in: dc, clip: clip.intersection(damage),
                                                    opacity: opacity, windowHeight: windowHeight, scale: scale)
        }, sublayers: { view, layer, clip, opacity in
            NSGraphicsContext.paint(layer, of: view, in: dc, clip: clip.intersection(damage), opacity: opacity, windowHeight: windowHeight, scale: scale)
        }, pushMask: { view, mask in
            NSGraphicsContext.pushMask(mask, of: view, in: dc, windowHeight: windowHeight, scale: scale)
        }, pushBounds: { view in
            NSGraphicsContext.pushBoundsClip(view, in: dc, windowHeight: windowHeight, scale: scale)
        }, popMask: { NSGraphicsContext.popMask($0, in: dc) })
    }
    #endif

    public func renderControls(_ draw: @escaping (NSView, NSRect, NSRect, CGFloat) -> Void) {
        render({ _ in }, controls: draw)
    }

    func renderControls(in dc: UnsafeMutableRawPointer, damage: NSRect?, windowHeight: CGFloat, scale: CGFloat,
                        _ draw: @escaping (NSView, NSRect, NSRect, CGFloat) -> Void) {
        render({ _ in }, preparesViews: damage == nil, initialClip: damage, controls: draw, pushMask: { view, mask in
            NSGraphicsContext.pushMask(mask, of: view, in: dc, windowHeight: windowHeight, scale: scale, composited: false)
        }, pushBounds: { view in
            NSGraphicsContext.pushBoundsClip(view, in: dc, windowHeight: windowHeight, scale: scale, composited: false)
        }, popMask: { NSGraphicsContext.popMask($0, in: dc) })
    }

    private func render(_ draw: (NSViewLayerSnapshot) -> Void,
                        preparesViews: Bool = true, initialClip: NSRect? = nil,
                        backing: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                        controls: ((NSView, NSRect, NSRect, CGFloat) -> Void)? = nil,
                        views: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                        materials: ((NSView, NSRect, NSRect, CGFloat) -> Void)? = nil,
                        shadows: ((NSView, NSRect, CGFloat) -> Void)? = nil,
                        bitmapEffects: ((NSView, ViewBitmapEffect, NSRect, CGFloat) -> Void)? = nil,
                        sublayers: ((NSView, CALayer, NSRect, CGFloat) -> Void)? = nil,
                        pushMask: ((NSView, CALayer) -> Int32?)? = nil,
                        pushBounds: ((NSView) -> Int32?)? = nil,
                        popMask: ((Int32) -> Void)? = nil) {
        guard let content else { return }
        if preparesViews {
            content.layoutSubtreeIfNeeded()
            updatePlatformPresentation()
        }
        let bounds = frame.isEmpty ? content.convert(content.bounds, to: nil) : NSRect(origin: .zero, size: frame.size)
        let clip = initialClip.map { bounds.intersection($0) } ?? bounds
        content.render(clip: clip, opacity: 1, drawLayer: draw, drawBacking: backing,
                       drawControl: controls, drawView: views, drawMaterial: materials, drawShadow: shadows,
                       drawBitmapEffect: bitmapEffects, drawSublayer: sublayers, pushLayerMask: pushMask, pushBoundsClip: pushBounds, popLayerMask: popMask)
    }
}
