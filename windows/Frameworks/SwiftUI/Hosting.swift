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

open class NSHostingView<Content: View>: NSView {
    public var rootView: Content { didSet { render() } }
    private var mounted: NSView?
    private var presentation: HostedPresentation?
    private var renderGeneration = 0
    private let buttonTarget = HostingButtonTarget()

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(frame: .zero)
        clipsToBounds = true
        render()
        frame.size = fittingSize
    }

    public required init?(coder: NSCoder) { return nil }

    open override var fittingSize: NSSize {
        guard let presentation, let mounted else { return .zero }
        return NSSize(width: presentation.width ?? mounted.fittingSize.width,
                      height: presentation.height ?? mounted.fittingSize.height)
    }

    open override func layout() {
        super.layout()
        let desired = fittingSize
        let size = NSSize(width: min(max(0, desired.width), bounds.width),
                          height: min(max(0, desired.height), bounds.height))
        mounted?.frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                width: size.width, height: size.height)
    }

    private func render() {
        renderGeneration += 1
        let generation = renderGeneration
        let description = withObservationTracking {
            rootView.hostedPresentation
        } onChange: { [weak self] in
            // Observation fires before mutation. Rebuild after it completes,
            // and ignore notifications belonging to a replaced root value.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.renderGeneration == generation else { return }
                self.render()
            }
        }
        presentation = description
        buttonTarget.invoke = nil
        switch description?.content {
        case .image(let image):
            let view = mounted as? HostingImageView ?? HostingImageView()
            view.image = image.image
            view.imageScaling = image.stretches ? .scaleAxesIndependently : .scaleProportionallyDown
            switch image.sampling {
            case .none: view.interpolation = .none
            case .low: view.interpolation = .low
            case .medium: view.interpolation = .medium
            case .high: view.interpolation = .high
            }
            mount(view)
        case .text(let text):
            let view = mounted as? NSTextField ?? NSTextField()
            view.stringValue = text.string
            view.font = text.nativeFont
            mount(view)
        case .button(let title, let action):
            let view = mounted as? NSButton ?? NSButton()
            view.title = title
            view.isEnabled = description?.disabled != true
            buttonTarget.invoke = action
            view.target = buttonTarget
            view.action = Selector(HostingButtonTarget.self) { $0.invoke?() }
            mount(view)
        case nil:
            mount(nil)
        }
        needsLayout = true
        needsDisplay = true
    }

    private func mount(_ view: NSView?) {
        guard mounted !== view else { return }
        mounted?.removeFromSuperview()
        mounted = view
        if let view { addSubview(view) }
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
