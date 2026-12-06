import Foundation

open class NSPopUpButton: NSButton {
    public var pullsDown: Bool
    private let popupMenu = NSMenu()
    private var selectedIndex: Int = -1

    public init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        self.pullsDown = flag
        super.init(frame: buttonFrame)
        menu = popupMenu
    }

    public override convenience init(frame: NSRect) {
        self.init(frame: frame, pullsDown: false)
    }

    public required init?(coder: NSCoder) {
        self.pullsDown = false
        super.init(coder: coder)
        menu = popupMenu
    }

    public var itemArray: [NSMenuItem] { popupMenu.items }
    public var numberOfItems: Int { popupMenu.numberOfItems }
    public var lastItem: NSMenuItem? { popupMenu.items.last }

    public var indexOfSelectedItem: Int { selectedIndex }
    public var selectedItem: NSMenuItem? {
        guard popupMenu.items.indices.contains(selectedIndex) else { return nil }
        return popupMenu.items[selectedIndex]
    }
    public var titleOfSelectedItem: String? { selectedItem?.title }

    open func addItem(withTitle title: String) {
        let item = NSMenuItem(title: title, action: Selector(NSPopUpButton.self, sender: NSMenuItem.self) { popup, chosen in
            MainActor.assumeIsolated { popup.choose(chosen) }
        }, keyEquivalent: "")
        item.target = self
        popupMenu.addItem(item)
        if selectedIndex < 0, !pullsDown {
            select(item)
        }
    }

    open func addItems(withTitles itemTitles: [String]) {
        for title in itemTitles { addItem(withTitle: title) }
    }

    open func removeAllItems() {
        popupMenu.removeAllItems()
        selectedIndex = -1
        title = ""
    }

    open func item(at index: Int) -> NSMenuItem? {
        guard popupMenu.items.indices.contains(index) else { return nil }
        return popupMenu.items[index]
    }

    open func item(withTitle title: String) -> NSMenuItem? {
        popupMenu.items.first { $0.title == title }
    }

    open func select(_ item: NSMenuItem?) {
        guard let item, let index = popupMenu.items.firstIndex(where: { $0 === item }) else {
            selectedIndex = -1
            return
        }
        selectItem(at: index)
    }

    open func selectItem(at index: Int) {
        guard popupMenu.items.indices.contains(index) else { return }
        for (i, item) in popupMenu.items.enumerated() {
            item.state = i == index ? .on : .off
        }
        selectedIndex = index
        title = popupMenu.items[index].title
        needsDisplay = true
    }

    open func selectItem(withTitle title: String) {
        if let item = item(withTitle: title) { select(item) }
    }

    @MainActor private func choose(_ item: NSMenuItem) {
        select(item)
        if let action {
            _ = NSApplication.shared.sendAction(action, to: target, from: self)
        }
    }

    open override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        MainActor.assumeIsolated {
            _ = popupMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: self)
        }
    }
}

open class NSProgressIndicator: NSView {
    public enum Style: UInt, Sendable {
        case bar = 0
        case spinning = 1
    }

    public var style: Style = .bar { didSet { needsDisplay = true } }
    public var controlSize: NSControl.ControlSize = .regular { didSet { needsDisplay = true } }
    public var isIndeterminate = true { didSet { needsDisplay = true } }
    public var isDisplayedWhenStopped = true { didSet { needsDisplay = true } }
    public var minValue: Double = 0 { didSet { needsDisplay = true } }
    public var maxValue: Double = 100 { didSet { needsDisplay = true } }
    public var doubleValue: Double = 0 { didSet { needsDisplay = true } }
    private var animating = false

    open func startAnimation(_ sender: Any?) {
        animating = true
        needsDisplay = true
    }

    open func stopAnimation(_ sender: Any?) {
        animating = false
        needsDisplay = true
    }
}

open class NSStackView: NSView {
    public var orientation: NSUserInterfaceLayoutOrientation = .horizontal { didSet { needsLayout = true } }
    public var spacing: CGFloat = 8 { didSet { needsLayout = true } }
    public var edgeInsets: NSEdgeInsets = NSEdgeInsetsZero { didSet { needsLayout = true } }
    public private(set) var arrangedSubviews: [NSView] = []

    public convenience init(views: [NSView]) {
        self.init(frame: .zero)
        for view in views { addArrangedSubview(view) }
        frame.size = fittingSize
    }

    open func addArrangedSubview(_ view: NSView) {
        if !arrangedSubviews.contains(where: { $0 === view }) {
            arrangedSubviews.append(view)
        }
        if view.superview !== self { addSubview(view) }
        needsLayout = true
    }

    open func removeArrangedSubview(_ view: NSView) {
        arrangedSubviews.removeAll { $0 === view }
        needsLayout = true
    }

    open override var fittingSize: NSSize {
        let visible = arrangedSubviews.filter { !$0.isHidden }
        let sizes = visible.map { $0.fittingSize == .zero ? $0.frame.size : $0.fittingSize }
        let gap = CGFloat(max(0, sizes.count - 1)) * spacing
        if orientation == .horizontal {
            let width = sizes.reduce(0) { $0 + $1.width } + gap + edgeInsets.left + edgeInsets.right
            let height = (sizes.map(\.height).max() ?? 0) + edgeInsets.top + edgeInsets.bottom
            return NSSize(width: width, height: height)
        }
        let width = (sizes.map(\.width).max() ?? 0) + edgeInsets.left + edgeInsets.right
        let height = sizes.reduce(0) { $0 + $1.height } + gap + edgeInsets.top + edgeInsets.bottom
        return NSSize(width: width, height: height)
    }

    open override func layout() {
        super.layout()
        let visible = arrangedSubviews.filter { !$0.isHidden }
        if orientation == .horizontal {
            var x = edgeInsets.left
            let availHeight = max(0, bounds.height - edgeInsets.top - edgeInsets.bottom)
            for view in visible {
                let s = view.fittingSize == .zero ? view.frame.size : view.fittingSize
                let y = edgeInsets.bottom + (availHeight - s.height) / 2
                view.frame = NSRect(x: x, y: y, width: s.width, height: s.height)
                x += s.width + spacing
            }
        } else {
            var y = edgeInsets.bottom
            let availWidth = max(0, bounds.width - edgeInsets.left - edgeInsets.right)
            for view in visible.reversed() {
                let s = view.fittingSize == .zero ? view.frame.size : view.fittingSize
                let x = edgeInsets.left + (availWidth - s.width) / 2
                view.frame = NSRect(x: x, y: y, width: s.width, height: s.height)
                y += s.height + spacing
            }
        }
    }
}

@MainActor
open class NSColorPanel: NSPanel {
    public static let shared = NSColorPanel()
    public static let colorDidChangeNotification = Notification.Name("NSColorPanelColorDidChangeNotification")

    public var color: NSColor = .black {
        didSet {
            NotificationCenter.default.post(name: Self.colorDidChangeNotification, object: self)
        }
    }
    public var showsAlpha = false
    public var isContinuous = false
    public weak var target: AnyObject?
    public var action: Selector?

    public func setTarget(_ target: AnyObject?) { self.target = target }
    public func setAction(_ selector: Selector?) { self.action = selector }
}
