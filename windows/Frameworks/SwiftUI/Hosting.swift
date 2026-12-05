import AppKit
import CoreGraphics
import Dispatch
import Foundation
import Observation

private final class HostingImageView: NSImageView {
    var interpolation: CGInterpolationQuality = .default

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = interpolation
        super.draw(dirtyRect)
    }
}

private final class HostingButtonTarget {
    var invoke: (() -> Void)?
}

private final class HostingButton: NSButton {
    var shortcut: KeyboardShortcut?

    @MainActor override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEnabled, !event.isARepeat, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        else { return false }
        switch (shortcut, event.keyCode) {
        case (.defaultAction, 36), (.defaultAction, 76), (.cancelAction, 53):
            performClick(self)
            return true
        default:
            return false
        }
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
}

private final class HostingTextField: NSTextField {
    var text: Binding<String>?
    var focus: HostedFocus?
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
private func openPicker(_ picker: HostedPicker, from view: NSButton) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    var targets: [HostingButtonTarget] = []
    for row in picker.rows {
        guard let title = row.title else {
            menu.addItem(.separator())
            continue
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = row.select != nil
        item.state = row.selected ? .on : .off
        if let select = row.select {
            let target = HostingButtonTarget()
            target.invoke = select
            item.target = target
            item.action = Selector(HostingButtonTarget.self) { $0.invoke?() }
            targets.append(target)
        }
        menu.addItem(item)
    }
    withExtendedLifetime(targets) {
        _ = menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: view.bounds.minY), in: view)
    }
}

private final class HostedMount {
    private let buttonTarget = HostingButtonTarget()
    private(set) var view: NSView?
    private var description: HostedPresentation?

    var isPresent: Bool { description != nil }

    func minimumSize(horizontal: Bool, proposedWidth: CGFloat? = nil) -> NSSize {
        guard let description else { return .zero }
        let padWidth = description.padding.left + description.padding.right
        let padHeight = description.padding.top + description.padding.bottom
        let contentWidth = (description.width ?? proposedWidth).map { max(0, $0 - padWidth) }
        let intrinsic: NSSize
        switch (description.content, view) {
        case (.spacer(let length), _):
            intrinsic = horizontal ? NSSize(width: length, height: 0) : NSSize(width: 0, height: length)
        case (.textField, let field as HostingTextField):
            let size = field.fittingSize(proposedWidth: contentWidth)
            intrinsic = NSSize(width: max(100, size.width + 12), height: max(24, size.height + 6))
        case (_, let text as NSTextField): intrinsic = text.fittingSize(proposedWidth: contentWidth)
        case (_, let stack as HostingStackView): intrinsic = stack.fittingSize(proposedWidth: contentWidth)
        case (_, let scroll as HostingScrollView): intrinsic = scroll.fittingSize(proposedWidth: contentWidth)
        case (_, let overlay as HostingOverlayView): intrinsic = overlay.fittingSize(proposedWidth: contentWidth)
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
        if maximum == .infinity { return true }
        if case .spacer = description.content { return true }
        if case .divider = description.content { return horizontal }
        if let overlay = view as? HostingOverlayView { return overlay.expands(horizontal: horizontal) }
        return (view as? HostingStackView)?.expands(horizontal: horizontal) == true
    }

    func baselineOffset(for height: CGFloat) -> CGFloat {
        let font = (view as? NSTextField)?.font ?? (view as? NSButton)?.font
        return max(0, height / 2 - (font?.pointSize ?? 13) * 0.35)
    }

    func view(withID id: AnyHashable) -> NSView? {
        if description?.id == id { return view }
        if let overlay = view as? HostingOverlayView { return overlay.view(withID: id) }
        return (view as? HostingStackView)?.view(withID: id)
    }

    func place(in rect: NSRect) {
        guard let description else { return }
        let inset = description.padding
        var frame = NSRect(x: rect.minX + inset.left, y: rect.minY + inset.bottom,
                           width: max(0, min(description.maxWidth ?? .infinity, rect.width) - inset.left - inset.right),
                           height: max(0, min(description.maxHeight ?? .infinity, rect.height) - inset.top - inset.bottom))
        if description.alignment != .center, let view {
            let size = (view as? HostingStackView)?.fittingSize(proposedWidth: frame.width) ?? view.fittingSize
            if !expands(horizontal: true) {
                let width = min(frame.width, size.width)
                if description.alignment == .top { frame.origin.x += (frame.width - width) / 2 }
                frame.size.width = width
            }
            if !expands(horizontal: false) {
                let height = min(frame.height, size.height)
                let remaining = frame.height - height
                frame.origin.y += description.alignment == .leading ? remaining / 2 : remaining
                frame.size.height = height
            }
        }
        view?.frame = frame
        (view as? HostingTextField)?.scheduleFocusUpdate()
    }

    func render(_ description: HostedPresentation?, in parent: NSView, disabled: Bool = false) {
        self.description = description
        let isDisabled = disabled || description?.disabled == true
        buttonTarget.invoke = nil
        switch description?.content {
        case .image(let image):
            let view = self.view as? HostingImageView ?? HostingImageView()
            view.image = image.image
            view.contentTintColor = image.foreground == .secondary ? .secondaryLabelColor : nil
            view.imageScaling = image.stretches ? .scaleAxesIndependently : .scaleProportionallyDown
            switch image.sampling {
            case .none: view.interpolation = .none
            case .low: view.interpolation = .low
            case .medium: view.interpolation = .medium
            case .high: view.interpolation = .high
            }
            mount(view, in: parent)
        case .text(let text):
            let view = self.view.flatMap { $0 is HostingTextField ? nil : $0 as? NSTextField } ?? NSTextField()
            view.stringValue = text.string
            view.font = text.nativeFont
            view.textColor = text.foreground == .secondary ? .secondaryLabelColor : nil
            view.wraps = text.wraps
            view.alignment = text.alignment
            mount(view, in: parent)
        case .textField(let field, let value):
            let view = self.view as? HostingTextField ?? HostingTextField(frame: .zero)
            view.text = field.text
            view.focus = description?.focus
            if view.isEditable == isDisabled { view.isEditable = !isDisabled }
            view.stringValue = value
            let prompt = field.prompt?.string ?? field.title
            if view.placeholderString != prompt { view.placeholderString = prompt }
            mount(view, in: parent)
            view.scheduleFocusUpdate()
        case .picker(let picker):
            let view = self.view as? HostingButton ?? HostingButton()
            view.title = picker.title
            view.image = nil
            view.imagePosition = .noImage
            view.contentTintColor = nil
            view.font = nil
            view.controlSize = description?.controlSize ?? .regular
            view.isBordered = true
            view.isEnabled = !isDisabled && picker.rows.contains { $0.select != nil }
            view.setButtonType(.momentaryPushIn)
            view.shortcut = description?.shortcut
            buttonTarget.invoke = { [weak view] in
                guard let view else { return }
                MainActor.assumeIsolated { openPicker(picker, from: view) }
            }
            view.target = buttonTarget
            view.action = Selector(HostingButtonTarget.self) { $0.invoke?() }
            mount(view, in: parent)
        case .divider:
            mount(view as? HostingDivider ?? HostingDivider(), in: parent)
        case .overlay(let base, let overlay):
            let view = self.view as? HostingOverlayView ?? HostingOverlayView()
            mount(view, in: parent)
            view.render(base, overlay: overlay, disabled: isDisabled)
        case .scroll(let content, let coordinator):
            let view = self.view as? HostingScrollView ?? HostingScrollView(frame: .zero)
            mount(view, in: parent)
            view.render(content, disabled: isDisabled)
            coordinator?.target = view
        case .section(let title, let child):
            let header = HostedChild(position: .ordinal(0), description: HostedPresentation(content: .text(Text(title))))
            let content = HostedChild(position: .ordinal(1), description: child)
            renderStack(.vertical(.leading, 8), children: [header, content], parent: parent, disabled: isDisabled)
        case .button(let label, let checked, let action):
            let view = self.view as? HostingButton ?? HostingButton()
            switch label {
            case .text(let text):
                view.title = text.string
                view.image = nil
                view.imagePosition = .noImage
                view.font = text.nativeFont
                view.contentTintColor = text.foreground == .secondary ? .secondaryLabelColor : nil
            case .image(let image):
                view.title = description?.label ?? image.image?.accessibilityDescription ?? ""
                view.image = image.image
                view.imagePosition = .imageOnly
                view.font = nil
                view.contentTintColor = image.foreground == .secondary ? .secondaryLabelColor : nil
            }
            view.controlSize = description?.controlSize ?? .regular
            view.isBordered = description?.borderless != true
            view.isEnabled = !isDisabled
            view.setButtonType(checked == nil ? .momentaryPushIn : .switch)
            view.state = checked == true ? .on : .off
            view.shortcut = description?.shortcut
            buttonTarget.invoke = action
            view.target = buttonTarget
            view.action = Selector(HostingButtonTarget.self) { $0.invoke?() }
            mount(view, in: parent)
        case .stack(let stack, let children):
            renderStack(stack, children: children, parent: parent, disabled: isDisabled)
        case .list(let children):
            renderStack(.vertical(.center, 8), children: children, parent: parent, disabled: isDisabled)
        case .spacer, nil:
            mount(nil, in: parent)
        }
    }

    private func renderStack(_ stack: HostedStack, children: [HostedChild], parent: NSView, disabled: Bool) {
        let view = self.view as? HostingStackView ?? HostingStackView()
        mount(view, in: parent)
        view.render(stack, children: children, disabled: disabled)
    }

    private func mount(_ view: NSView?, in parent: NSView) {
        guard self.view !== view else { return }
        self.view?.removeFromSuperview()
        self.view = view
        if let view { parent.addSubview(view) }
    }
}

private final class HostingOverlayView: NSView {
    private let base = HostedMount()
    private let overlay = HostedMount()

    func render(_ content: HostedPresentation?, overlay: HostedPresentation?, disabled: Bool) {
        base.render(content, in: self, disabled: disabled)
        self.overlay.render(overlay, in: self, disabled: disabled)
        if let view = self.overlay.view, subviews.last !== view { addSubview(view) }
        needsLayout = true
    }

    func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        base.minimumSize(horizontal: false, proposedWidth: proposedWidth)
    }

    func expands(horizontal: Bool) -> Bool { base.expands(horizontal: horizontal) }

    func view(withID id: AnyHashable) -> NSView? {
        overlay.view(withID: id) ?? base.view(withID: id)
    }

    override func layout() {
        super.layout()
        base.place(in: bounds)
        let ideal = overlay.minimumSize(horizontal: false, proposedWidth: bounds.width)
        let width = overlay.expands(horizontal: true) ? bounds.width : min(bounds.width, ideal.width)
        let height = overlay.expands(horizontal: false) ? bounds.height : min(bounds.height, ideal.height)
        overlay.place(in: NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height))
    }
}

private final class HostingScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class HostingScrollView: NSScrollView, HostedScrollTarget {
    private let document = HostingScrollDocument(frame: .zero)
    private let mounted = HostedMount()
    private var requestedTarget: (id: AnyHashable, anchor: UnitPoint?)?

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

    func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        let size = mounted.minimumSize(horizontal: false, proposedWidth: proposedWidth)
        return NSSize(width: size.width, height: min(size.height, 96))
    }

    override func layout() {
        let width = bounds.width
        let height = mounted.minimumSize(horizontal: false, proposedWidth: width).height
        let size = NSSize(width: width, height: max(height, bounds.height))
        if document.frame.size != size { document.frame.size = size }
        mounted.place(in: NSRect(origin: .zero, size: size))
        document.layoutSubtreeIfNeeded()
        super.layout()
        revealRequestedTarget()
    }

    @MainActor func scroll(to id: AnyHashable, anchor: UnitPoint?) {
        requestedTarget = (id, anchor)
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
        if let anchor = requestedTarget.anchor {
            let fromTop = 1 - anchor.verticalFraction
            origin.y = target.minY - (visible.height - target.height) * fromTop
        } else if target.minY < visible.minY {
            origin.y = target.minY
        } else if target.maxY > visible.maxY {
            origin.y = target.maxY - visible.height
        }
        contentView.scroll(to: origin)
    }
}

private final class HostingStackView: NSView {
    private var stack = HostedStack.vertical(.center, 8)
    private var children: [HostedMount] = []
    private var mounts: [HostedPosition: HostedMount] = [:]

    func render(_ stack: HostedStack, children descriptions: [HostedChild], disabled: Bool) {
        self.stack = stack
        var next: [HostedPosition: HostedMount] = [:]
        children = descriptions.map { child in
            let mount = mounts.removeValue(forKey: child.position) ?? HostedMount()
            mount.render(child.description, in: self, disabled: disabled)
            next[child.position] = mount
            return mount
        }
        for obsolete in mounts.values { obsolete.render(nil, in: self) }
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
        children.contains { child in
            // A spacer only expands along the axis of its own stack.
            (horizontal == stack.horizontal || child.view != nil) && child.expands(horizontal: horizontal)
        }
    }

    private var visibleChildren: [HostedMount] { children.filter(\.isPresent) }

    func fittingSize(proposedWidth: CGFloat?) -> NSSize {
        let visible = visibleChildren
        let sizes = visible.map { $0.minimumSize(horizontal: stack.horizontal,
                                                 proposedWidth: stack.horizontal ? nil : proposedWidth) }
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
        let horizontal = stack.horizontal
        let flexibleCount = visible.count { $0.expands(horizontal: horizontal) }
        let ideal = fittingSize(proposedWidth: bounds.width)
        let extra = horizontal ? bounds.width - ideal.width : bounds.height - ideal.height
        let flexLength = flexibleCount > 0 ? max(0, extra) / CGFloat(flexibleCount) : 0
        var cursor = horizontal ? bounds.minX : bounds.maxY

        for child in visible {
            var size = child.minimumSize(horizontal: horizontal, proposedWidth: horizontal ? nil : bounds.width)
            if horizontal {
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

    private func crossOrigin(for size: NSSize, child: HostedMount) -> CGFloat {
        switch stack {
        case .horizontal(.top, _): return bounds.maxY - size.height
        case .horizontal(.center, _): return bounds.midY - size.height / 2
        case .horizontal(.bottom, _): return bounds.minY
        case .horizontal(.firstTextBaseline, _): return bounds.midY - 13 * 0.35 - child.baselineOffset(for: size.height)
        case .vertical(.leading, _): return bounds.minX
        case .vertical(.center, _): return bounds.midX - size.width / 2
        case .vertical(.trailing, _): return bounds.maxX - size.width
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

open class NSHostingView<Content: View>: NSView {
    public var rootView: Content { didSet { render() } }
    private let mounted = HostedMount()
    private let state = HostingStateContext()
    private var renderGeneration = 0
    private var updateSheetsPending = false
    private var presentedSheets: [[HostedPosition]: PresentedHostingSheet] = [:]

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(frame: .zero)
        clipsToBounds = true
        render()
        frame.size = fittingSize
    }

    public required init?(coder: NSCoder) { return nil }

    open override var fittingSize: NSSize { mounted.minimumSize(horizontal: true) }

    open override func layout() {
        super.layout()
        let ideal = mounted.minimumSize(horizontal: true, proposedWidth: bounds.width)
        let width = mounted.expands(horizontal: true) ? bounds.width : min(ideal.width, bounds.width)
        let height = mounted.expands(horizontal: false) ? bounds.height : min(ideal.height, bounds.height)
        mounted.place(in: NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                 width: width, height: height))
    }

    @MainActor open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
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

    private func render() {
        state.beginUpdate()
        renderGeneration += 1
        let generation = renderGeneration
        var environment = EnvironmentValues()
        environment.dismiss = DismissAction { [weak self] in
            guard let sheet = self?.window, let parent = sheet.sheetParent else { return }
            parent.endSheet(sheet)
        }
        let description = withObservationTracking {
            rootView.hostedPresentation(at: HostedIdentity(state: state, environment: environment))
        } onChange: { [weak self] in
            // Observation fires before mutation. Rebuild after it completes,
            // and ignore notifications belonging to a replaced root value.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.renderGeneration == generation else { return }
                self.render()
            }
        }
        state.finishUpdate()
        mounted.render(description, in: self)
        needsLayout = true
        needsDisplay = true
        state.updateVisibility(window != nil)
        state.reportChanges()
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

    public var rootView: Content {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    open override var preferredContentSize: NSSize {
        get { sizingOptions.contains(.preferredContentSize) ? hostingView.fittingSize : super.preferredContentSize }
        set { super.preferredContentSize = newValue }
    }

    public init(rootView: Content) {
        hostingView = NSHostingView(rootView: rootView)
        super.init(view: hostingView)
    }
}
