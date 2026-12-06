import Foundation
import WinSDK

public struct NSEdgeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

public let NSEdgeInsetsZero = NSEdgeInsets()

open class NSClipView: NSView {
    fileprivate weak var scrollOwner: NSScrollView?
    public var drawsBackground = true { didSet { needsDisplay = true } }
    public var backgroundColor = NSColor.windowBackgroundColor { didSet { needsDisplay = true } }

    fileprivate var document: NSView?
    public var documentView: NSView? {
        get { document }
        set {
            guard document !== newValue else { return }
            document?.removeFromSuperview()
            if let oldClip = newValue?.superview as? NSClipView, oldClip !== self, oldClip.documentView === newValue {
                oldClip.documentView = nil
            }
            document = newValue
            if let newValue { addSubview(newValue) }
            constrainCurrentPosition(reset: true)
            scrollOwner?.needsLayout = true
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        clipsToBounds = true
    }

    open override var isFlipped: Bool { documentView?.isFlipped ?? true }

    public var documentVisibleRect: NSRect {
        guard let documentView else { return .zero }
        return convert(bounds, to: documentView)
    }

    open func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        guard let documentView else { return NSRect(origin: .zero, size: proposed.size) }
        let inset = scrollOwner?.contentInsets ?? .init()
        let lowerY = isFlipped ? inset.top : inset.bottom
        let upperY = isFlipped ? inset.bottom : inset.top
        let document = documentView.frame
        let minX = document.minX - inset.left
        let minY = document.minY - lowerY
        let maxX = max(minX, document.maxX + inset.right - proposed.width)
        let maxY = max(minY, document.maxY + upperY - proposed.height)
        let x = proposed.minX.isFinite ? min(maxX, max(minX, proposed.minX)) : minX
        let y = proposed.minY.isFinite ? min(maxY, max(minY, proposed.minY)) : minY
        return NSRect(x: x, y: y, width: proposed.width, height: proposed.height)
    }

    open override func setBoundsOrigin(_ newOrigin: NSPoint) {
        let old = bounds.origin
        let proposed = NSRect(origin: newOrigin, size: bounds.size)
        super.setBoundsOrigin(constrainBoundsRect(proposed).origin)
        if bounds.origin != old { scrollOwner?.reflectScrolledClipView(self) }
    }

    open override func setBoundsSize(_ newSize: NSSize) {
        let old = bounds
        super.setBoundsSize(newSize)
        let constrained = constrainBoundsRect(bounds)
        if constrained.origin != bounds.origin { super.setBoundsOrigin(constrained.origin) }
        if bounds != old { scrollOwner?.reflectScrolledClipView(self) }
    }

    open func scroll(to origin: NSPoint) { setBoundsOrigin(origin) }

    fileprivate func constrainCurrentPosition(reset: Bool = false) {
        if reset, let documentView {
            let inset = scrollOwner?.contentInsets ?? .init()
            let y = isFlipped ? documentView.frame.minY - inset.top : documentView.frame.maxY + inset.top - bounds.height
            scroll(to: NSPoint(x: documentView.frame.minX - inset.left, y: y))
        } else {
            scroll(to: bounds.origin)
        }
    }

    func documentFrameChanged(_ view: NSView) {
        guard view === document else { return }
        constrainCurrentPosition()
        scrollOwner?.needsLayout = true
    }

    @discardableResult
    func reveal(_ rect: NSRect) -> Bool {
        let before = bounds.origin
        var origin = before
        if rect.minX < bounds.minX { origin.x = rect.minX }
        else if rect.maxX > bounds.maxX { origin.x = rect.maxX - bounds.width }
        if rect.minY < bounds.minY { origin.y = rect.minY }
        else if rect.maxY > bounds.maxY { origin.y = rect.maxY - bounds.height }
        scroll(to: origin)
        return bounds.origin != before
    }

    @MainActor open override func draw(_ dirtyRect: NSRect) {
        if drawsBackground {
            NSGraphicsContext.current?.cgContext.setFillColor(backgroundColor.cgColor)
            NSGraphicsContext.current?.cgContext.fill(dirtyRect)
        }
    }
}

open class NSScrollView: NSView {
    public enum Elasticity: Int, Sendable {
        case automatic = 0
        case none = 1
        case allowed = 2
    }

    public static let willStartLiveScrollNotification = Notification.Name("NSScrollViewWillStartLiveScrollNotification")
    public static let didLiveScrollNotification = Notification.Name("NSScrollViewDidLiveScrollNotification")
    public static let didEndLiveScrollNotification = Notification.Name("NSScrollViewDidEndLiveScrollNotification")
    public static let willStartLiveMagnifyNotification = Notification.Name("NSScrollViewWillStartLiveMagnifyNotification")
    public static let didEndLiveMagnifyNotification = Notification.Name("NSScrollViewDidEndLiveMagnifyNotification")

    public let contentView = NSClipView(frame: .zero)
    public var contentSize: NSSize { contentView.bounds.size }
    public var documentVisibleRect: NSRect { contentView.documentVisibleRect }

    public var documentView: NSView? {
        get { contentView.documentView }
        set { contentView.documentView = newValue }
    }

    public var drawsBackground: Bool {
        get { contentView.drawsBackground }
        set { contentView.drawsBackground = newValue }
    }

    public var backgroundColor: NSColor {
        get { contentView.backgroundColor }
        set { contentView.backgroundColor = newValue }
    }

    public var contentInsets = NSEdgeInsetsZero { didSet { needsLayout = true } }
    public var automaticallyAdjustsContentInsets = true
    public var verticalScrollElasticity: Elasticity = .automatic
    public var horizontalScrollElasticity: Elasticity = .automatic
    public var allowsMagnification = false
    public var minMagnification: CGFloat = 0.25
    public var maxMagnification: CGFloat = 4.0
    public var magnification: CGFloat = 1.0 {
        didSet {
            magnification = min(maxMagnification, max(minMagnification, magnification))
            needsLayout = true
        }
    }
    public var hasVerticalScroller = false { didSet { needsLayout = true } }
    public var hasHorizontalScroller = false { didSet { needsLayout = true } }
    public var autohidesScrollers = false { didSet { needsLayout = true } }
    public var scrollerStyle: NSScroller.Style = .overlay { didSet { needsLayout = true } }
    public var horizontalLineScroll: CGFloat = 16
    public var verticalLineScroll: CGFloat = 16

    public var verticalScroller: NSScroller? { didSet { mountScroller(verticalScroller, replacing: oldValue, vertical: true) } }
    public var horizontalScroller: NSScroller? { didSet { mountScroller(horizontalScroller, replacing: oldValue, vertical: false) } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        contentView.scrollOwner = self
        addSubview(contentView)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        contentView.scrollOwner = self
        addSubview(contentView)
    }

    open override var isFlipped: Bool { true }

    private func mountScroller(_ scroller: NSScroller?, replacing old: NSScroller?, vertical: Bool) {
        old?.removeFromSuperview()
        old?.onScroll = nil
        if let scroller {
            scroller.isVertical = vertical
            scroller.onScroll = { [weak self] value in self?.scroll(toFraction: value, vertical: vertical) }
            addSubview(scroller)
        }
        needsLayout = true
    }

    open override func layout() {
        super.layout()
        if hasVerticalScroller && verticalScroller == nil { verticalScroller = NSScroller(frame: .zero) }
        if hasHorizontalScroller && horizontalScroller == nil { horizontalScroller = NSScroller(frame: .zero) }
        let document = documentView?.frame.size ?? .zero
        let width = document.width + contentInsets.left + contentInsets.right
        let height = document.height + contentInsets.top + contentInsets.bottom
        let verticalWidth = verticalScroller.map { type(of: $0).scrollerWidth(for: $0.controlSize, scrollerStyle: scrollerStyle) } ?? 0
        let horizontalHeight = horizontalScroller.map { type(of: $0).scrollerWidth(for: $0.controlSize, scrollerStyle: scrollerStyle) } ?? 0
        var verticalVisible = hasVerticalScroller && (!autohidesScrollers || height > bounds.height)
        let horizontalVisible = hasHorizontalScroller && (!autohidesScrollers ||
            width > bounds.width - (scrollerStyle == .legacy && verticalVisible ? verticalWidth : 0))
        if scrollerStyle == .legacy && horizontalVisible && hasVerticalScroller && height > bounds.height - horizontalHeight {
            verticalVisible = true
        }
        let clipWidth = max(0, bounds.width - (scrollerStyle == .legacy && verticalVisible ? verticalWidth : 0))
        let clipHeight = max(0, bounds.height - (scrollerStyle == .legacy && horizontalVisible ? horizontalHeight : 0))
        contentView.frame = NSRect(x: bounds.minX, y: bounds.minY, width: clipWidth, height: clipHeight)
        contentView.constrainCurrentPosition()

        verticalScroller?.isHidden = !verticalVisible
        verticalScroller?.scrollerStyle = scrollerStyle
        verticalScroller?.frame = NSRect(x: bounds.maxX - verticalWidth, y: bounds.minY, width: verticalWidth,
                                         height: max(0, bounds.height - (horizontalVisible ? horizontalHeight : 0)))
        horizontalScroller?.isHidden = !horizontalVisible
        horizontalScroller?.scrollerStyle = scrollerStyle
        horizontalScroller?.frame = NSRect(x: bounds.minX, y: bounds.maxY - horizontalHeight, width: clipWidth, height: horizontalHeight)
        reflectScrolledClipView(contentView)
    }

    open func reflectScrolledClipView(_ clip: NSClipView) {
        guard clip === contentView else { return }
        let (minimum, maximum) = scrollLimits
        let x = maximum.x - minimum.x
        let y = maximum.y - minimum.y
        horizontalScroller?.update(value: x == 0 ? 0 : (clip.bounds.minX - minimum.x) / x,
                                   proportion: clip.bounds.width / max(1, clip.bounds.width + x))
        let top = clip.isFlipped ? clip.bounds.minY - minimum.y : maximum.y - clip.bounds.minY
        verticalScroller?.update(value: y == 0 ? 0 : top / y,
                                 proportion: clip.bounds.height / max(1, clip.bounds.height + y))
    }

    private var scrollLimits: (NSPoint, NSPoint) {
        let size = contentView.bounds.size
        let min = contentView.constrainBoundsRect(NSRect(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude,
                                                          width: size.width, height: size.height)).origin
        let max = contentView.constrainBoundsRect(NSRect(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude,
                                                          width: size.width, height: size.height)).origin
        return (min, max)
    }

    private func scroll(toFraction value: CGFloat, vertical: Bool) {
        let (min, max) = scrollLimits
        var point = contentView.bounds.origin
        if vertical {
            let position = contentView.isFlipped ? value : 1 - value
            point.y = min.y + (max.y - min.y) * position
        } else {
            point.x = min.x + (max.x - min.x) * value
        }
        contentView.scroll(to: point)
    }

    @MainActor open override func scrollWheel(with event: NSEvent) {
        let before = contentView.bounds.origin
        let xScale = event.hasPreciseScrollingDeltas ? 1 : wheelDistance(horizontal: true)
        let yScale = event.hasPreciseScrollingDeltas ? 1 : wheelDistance(horizontal: false)
        // Native AppKit deltas increase toward the leading edge. The clip
        // offset increases toward the bottom only when the document is flipped.
        let direction: CGFloat = contentView.isFlipped ? -1 : 1
        contentView.scroll(to: NSPoint(x: before.x - event.scrollingDeltaX * xScale,
                                       y: before.y + direction * event.scrollingDeltaY * yScale))
        if contentView.bounds.origin == before { super.scrollWheel(with: event) }
    }

    private func wheelDistance(horizontal: Bool) -> CGFloat {
        var lines: UINT = 3
        let action = horizontal ? SPI_GETWHEELSCROLLCHARS : SPI_GETWHEELSCROLLLINES
        _ = SystemParametersInfoW(UINT(action), 0, &lines, 0)
        let line = horizontal ? horizontalLineScroll : verticalLineScroll
        let visible = horizontal ? contentSize.width : contentSize.height
        return lines == UINT.max ? max(0, visible - line) : CGFloat(lines) * line
    }
}
