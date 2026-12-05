import AppKit
import Observation

/// Find in page, top trailing over the page: glyph, field, "2/7", previous, next, close.
@MainActor
final class FindBarView: NSView, NSTextFieldDelegate {
    private let overlay: OverlayState
    private let onFind: (String, Bool) -> Void   // query, forward
    private let onClose: () -> Void
    private let card = MaterialCardView(radius: 10)
    private let glyph = NSImageView()
    private let field = NSTextField()
    #if os(Windows)
    private let count = NSTextField(labelWithString: "")
    private let textInset: CGFloat = 0
    #else
    private let count = NSTextField.sidebarLabel(size: 11)
    private let textInset = SidebarText.inset
    #endif
    private var buttons: [ClosureButton] = []
    private var lastFocusToken = 0
    private var wasVisible = false

    init(overlay: OverlayState, onFind: @escaping (String, Bool) -> Void, onClose: @escaping () -> Void) {
        self.overlay = overlay
        self.onFind = onFind
        self.onClose = onClose
        super.init(frame: .zero)
        addSubview(card)
        #if os(Windows)
        glyph.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        #else
        glyph.image = SidebarSymbols.image("magnifyingglass", size: 13)
        #endif
        glyph.contentTintColor = .secondaryLabelColor
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
        field.isEditable = true
        field.isBordered = false
        #if os(macOS)
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        #endif
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Find in page"
        field.delegate = self
        addSubview(field)
        #if os(Windows)
        count.font = .systemFont(ofSize: 11)
        #else
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        #endif
        count.textColor = .secondaryLabelColor
        addSubview(count)
        for (symbol, run) in [("chevron.up", { [weak self] in self.map { $0.onFind($0.overlay.findQuery, false) } }),
                              ("chevron.down", { [weak self] in self.map { $0.onFind($0.overlay.findQuery, true) } }),
                              ("xmark", { [weak self] in self?.onClose() })] as [(String, () -> Void)] {
            let b = ClosureButton(symbol: symbol, size: 13, onPress: run)
            buttons.append(b)
            addSubview(b)
        }
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func observe() {
        let (visible, query, matches, active, token) = withObservationTracking {
            (overlay.findVisible, overlay.findQuery, overlay.findMatchCount, overlay.findActiveMatch, overlay.findFocusToken)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        for v in subviews { v.isHidden = !visible }
        if field.stringValue != query { field.stringValue = query }
        if let matches, !query.isEmpty {
            count.stringValue = "\(matches == 0 ? 0 : active)/\(matches)"
            count.isHidden = !visible
        } else {
            count.stringValue = ""
            count.isHidden = true
        }
        // Ask on Page's card stands in for the bar while its setting is on: its field takes the keys.
        if visible, !isHidden, !wasVisible || token != lastFocusToken { window?.makeFirstResponder(field) }
        wasVisible = visible
        lastFocusToken = token
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if overlay.findVisible, !isHidden { window?.makeFirstResponder(field) }
    }

    func controlTextDidChange(_ obj: Notification) {
        overlay.findQuery = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        #if os(Windows)
        let insertNewline = Selector("insertNewline:")
        let cancelOperation = Selector("cancelOperation:")
        #else
        let insertNewline = #selector(NSResponder.insertNewline(_:))
        let cancelOperation = #selector(NSResponder.cancelOperation(_:))
        #endif
        switch selector {
        case insertNewline:
            onFind(overlay.findQuery, !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false))
            return true
        case cancelOperation:
            onClose()
            return true
        default:
            return false
        }
    }

    override func layout() {
        super.layout()
        MainActor.assumeIsolated { arrangeBar() }
    }

    private func arrangeBar() {
        card.frame = bounds
        let h = bounds.height
        // padding 10, glyph, 6, field (flexible), 6, count, 6, ▲, 6, ▼, 6, ✕, padding 10.
        var x = bounds.width - 10
        for b in buttons.reversed() {
            let s = b.image?.size ?? .zero
            b.frame = NSRect(x: x - s.width, y: (h - s.height) / 2, width: s.width, height: s.height)
            x -= s.width + 6
        }
        if !count.isHidden {
            #if os(Windows)
            let w = ceil(count.fittingSize.width)
            #else
            let w = ceil(count.attributedStringValue.size().width)
            #endif
            count.frame = NSRect(x: x - w - textInset, y: (h - 14) / 2, width: w + 2 * textInset, height: 14)
            x -= w + 6
        }
        let gw = glyph.image?.size.width ?? 14
        glyph.frame = NSRect(x: 10, y: 0, width: gw, height: h)
        let fx = 10 + gw + 6
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: fx - textInset, y: (h - fh) / 2, width: max(0, x - fx + 2 * textInset), height: fh)
    }
}
