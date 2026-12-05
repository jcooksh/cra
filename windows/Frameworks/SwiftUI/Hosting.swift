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

private final class HostedMount {
    private let buttonTarget = HostingButtonTarget()
    private(set) var view: NSView?
    private var description: HostedPresentation?

    var isPresent: Bool { description != nil }

    func minimumSize(horizontal: Bool) -> NSSize {
        guard let description else { return .zero }
        var intrinsic = view?.fittingSize ?? .zero
        if case .spacer(let length) = description.content {
            intrinsic = horizontal ? NSSize(width: length, height: 0) : NSSize(width: 0, height: length)
        }
        return NSSize(width: max(0, (description.width ?? intrinsic.width) + description.padding.left + description.padding.right),
                      height: max(0, (description.height ?? intrinsic.height) + description.padding.top + description.padding.bottom))
    }

    func expands(horizontal: Bool) -> Bool {
        guard let description, (horizontal ? description.width : description.height) == nil else { return false }
        if case .spacer = description.content { return true }
        return (view as? HostingStackView)?.expands(horizontal: horizontal) == true
    }

    func place(in rect: NSRect) {
        guard let description else { return }
        let inset = description.padding
        view?.frame = NSRect(x: rect.minX + inset.left, y: rect.minY + inset.bottom,
                             width: max(0, rect.width - inset.left - inset.right),
                             height: max(0, rect.height - inset.top - inset.bottom))
    }

    func render(_ description: HostedPresentation?, in parent: NSView, disabled: Bool = false) {
        self.description = description
        let isDisabled = disabled || description?.disabled == true
        buttonTarget.invoke = nil
        switch description?.content {
        case .image(let image):
            let view = self.view as? HostingImageView ?? HostingImageView()
            view.image = image.image
            view.imageScaling = image.stretches ? .scaleAxesIndependently : .scaleProportionallyDown
            switch image.sampling {
            case .none: view.interpolation = .none
            case .low: view.interpolation = .low
            case .medium: view.interpolation = .medium
            case .high: view.interpolation = .high
            }
            mount(view, in: parent)
        case .text(let text):
            let view = self.view as? NSTextField ?? NSTextField()
            view.stringValue = text.string
            view.font = text.nativeFont
            view.textColor = text.foreground == .secondary ? .secondaryLabelColor : nil
            mount(view, in: parent)
        case .button(let title, let action):
            let view = self.view as? NSButton ?? NSButton()
            view.title = title
            view.isEnabled = !isDisabled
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

    private func renderStack(_ stack: HostedStack, children: [HostedPresentation?], parent: NSView, disabled: Bool) {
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

private final class HostingStackView: NSView {
    private var stack = HostedStack.vertical(.center, 8)
    private var children: [HostedMount] = []

    func render(_ stack: HostedStack, children descriptions: [HostedPresentation?], disabled: Bool) {
        self.stack = stack
        while children.count > descriptions.count {
            children.removeLast().render(nil, in: self)
        }
        while children.count < descriptions.count { children.append(HostedMount()) }
        for (child, description) in zip(children, descriptions) {
            child.render(description, in: self, disabled: disabled)
        }
        needsLayout = true
    }

    func expands(horizontal: Bool) -> Bool {
        children.contains { child in
            // A spacer only expands along the axis of its own stack.
            (horizontal == stack.horizontal || child.view != nil) && child.expands(horizontal: horizontal)
        }
    }

    private var visibleChildren: [HostedMount] { children.filter(\.isPresent) }

    override var fittingSize: NSSize {
        let visible = visibleChildren
        let sizes = visible.map { $0.minimumSize(horizontal: stack.horizontal) }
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
        let ideal = fittingSize
        let extra = horizontal ? bounds.width - ideal.width : bounds.height - ideal.height
        let flexLength = flexibleCount > 0 ? max(0, extra) / CGFloat(flexibleCount) : 0
        var cursor = horizontal ? bounds.minX : bounds.maxY

        for child in visible {
            var size = child.minimumSize(horizontal: horizontal)
            if horizontal {
                if child.expands(horizontal: true) { size.width += flexLength }
                if child.expands(horizontal: false) { size.height = bounds.height }
                size.height = min(size.height, bounds.height)
                child.place(in: NSRect(x: cursor, y: crossOrigin(for: size), width: size.width, height: size.height))
                cursor += size.width + stack.spacing
            } else {
                if child.expands(horizontal: false) { size.height += flexLength }
                if child.expands(horizontal: true) { size.width = bounds.width }
                size.width = min(size.width, bounds.width)
                child.place(in: NSRect(x: crossOrigin(for: size), y: cursor - size.height, width: size.width, height: size.height))
                cursor -= size.height + stack.spacing
            }
        }
    }

    private func crossOrigin(for size: NSSize) -> CGFloat {
        switch stack {
        case .horizontal(.top, _): return bounds.maxY - size.height
        case .horizontal(.center, _): return bounds.midY - size.height / 2
        case .horizontal(.bottom, _): return bounds.minY
        case .vertical(.leading, _): return bounds.minX
        case .vertical(.center, _): return bounds.midX - size.width / 2
        case .vertical(.trailing, _): return bounds.maxX - size.width
        }
    }
}

open class NSHostingView<Content: View>: NSView {
    public var rootView: Content { didSet { render() } }
    private let mounted = HostedMount()
    private let state = HostingStateContext()
    private var renderGeneration = 0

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
        let ideal = fittingSize
        let width = mounted.expands(horizontal: true) ? bounds.width : min(ideal.width, bounds.width)
        let height = mounted.expands(horizontal: false) ? bounds.height : min(ideal.height, bounds.height)
        mounted.place(in: NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                 width: width, height: height))
    }

    private func render() {
        renderGeneration += 1
        let generation = renderGeneration
        let description = withObservationTracking {
            rootView.hostedPresentation(at: HostedIdentity(state: state))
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
