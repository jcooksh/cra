#if os(Windows)
@_spi(WindowsDrawing) import AppKit
@_spi(WindowsDrawing) import CoreGraphics
#else
import AppKit
#endif
import CraCore

/// One suggestion: icon, "Title — detail", and "Switch to Tab" + arrow for open tabs.
/// Favicons measured once (CraCore FaviconInk) and their template copies, kept as long as the image is.
@MainActor
enum FaviconMarks {
    #if os(Windows)
    private final class CachedIcon {
        weak var source: NSImage?
        let light: Bool
        var template: NSImage?

        @MainActor init(_ image: NSImage) {
            source = image
            light = FaviconMarks.measure(image)?.isLightMark ?? false
        }
    }

    private static var windowsCache: [ObjectIdentifier: CachedIcon] = [:]

    private static func cached(_ image: NSImage) -> CachedIcon {
        let id = ObjectIdentifier(image)
        if let icon = windowsCache[id], icon.source === image { return icon }
        if windowsCache.count >= 256 {
            windowsCache = windowsCache.filter { $0.value.source != nil }
            if windowsCache.count >= 256 { windowsCache.removeAll(keepingCapacity: true) }
        }
        let entry = CachedIcon(image)
        windowsCache[id] = entry
        return entry
    }

    static func isLightMark(_ image: NSImage) -> Bool { cached(image).light }

    static func template(of image: NSImage) -> NSImage {
        let entry = cached(image)
        if let template = entry.template { return template }
        let template = image.templateImage() ?? image
        entry.template = template
        return template
    }

    @MainActor private static func measure(_ image: NSImage) -> FaviconInk? {
        guard let bitmap = image.windowsBitmap, bitmap.width > 0, bitmap.height > 0 else { return nil }
        let side = 24
        let pixels = bitmap.windowsBGRA.withUnsafeBytes { bytes -> [UInt8] in
            let pixels = bytes.bindMemory(to: UInt8.self)
            var sampled: [UInt8] = []
            sampled.reserveCapacity(side * side * 4)
            for y in 0..<side {
                for x in 0..<side {
                    let offset = ((y * bitmap.height / side) * bitmap.width + x * bitmap.width / side) * 4
                    sampled.append(pixels[offset + 2])
                    sampled.append(pixels[offset + 1])
                    sampled.append(pixels[offset])
                    sampled.append(pixels[offset + 3])
                }
            }
            return sampled
        }
        return FaviconInk(rgbaPremultiplied: pixels)
    }
    #else
    private static let marks = NSMapTable<NSImage, NSNumber>.weakToStrongObjects()
    private static let templates = NSMapTable<NSImage, NSImage>.weakToStrongObjects()

    static func isLightMark(_ image: NSImage) -> Bool {
        if let known = marks.object(forKey: image) { return known.boolValue }
        let answer = measure(image)?.isLightMark ?? false
        marks.setObject(NSNumber(value: answer), forKey: image)
        return answer
    }

    /// The image drawn by its shape only, in the view's tint.
    static func template(of image: NSImage) -> NSImage {
        if let t = templates.object(forKey: image) { return t }
        let t = (image.copy() as? NSImage) ?? image
        t.isTemplate = true
        templates.setObject(t, forKey: image)
        return t
    }

    private static func measure(_ image: NSImage) -> FaviconInk? {
        let side = 24
        var rect = NSRect(x: 0, y: 0, width: side, height: side)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? FaviconInk(rgbaPremultiplied: pixels) : nil
    }
    #endif
}

final class CommandBarRowView: NSView {
    var onHover: () -> Void = {}
    var onClick: () -> Void = {}
    /// Arc's ✕ on a visited page's row (#779).
    var onDelete: () -> Void = {}
    private let iconBox = NSView()
    private let icon = NSImageView()
    private let emoji = NSTextField.sidebarLabel(size: 16)
    private let label = NSTextField.sidebarLabel(size: 14)
    private let trailing = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private let arrowBox = NSView()
    private let arrow = NSImageView()
    /// Arc's Delete Suggestion (#779): a 24 pt ✕ tile where the arrow goes, on the row the pointer is on.
    private let deleteTile = CommandBarDeleteTile()
    /// A space's row: the space in a pill after "Focus on", its emoji then its name (CommandBarSpaceRow).
    private let pill = NSView()
    private let pillEmoji = NSTextField.sidebarLabel(size: 11)
    private let pillName = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private var shown: (Suggestion, NSImage?, Bool, NSColor, String?, Bool, Bool, Bool)?

    private static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        #if os(Windows)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
        #else
        return SidebarSymbols.image(name, size: size, weight: weight)
        #endif
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 4
        iconBox.layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        arrowBox.wantsLayer = true
        arrowBox.layer?.cornerRadius = 4
        arrowBox.layer?.cornerCurve = .continuous
        arrow.image = Self.symbol("arrow.right", size: 17, weight: .medium)
        arrow.imageScaling = .scaleNone
        label.lineBreakMode = .byTruncatingTail
        trailing.textColor = .secondaryLabelColor
        deleteTile.wantsLayer = true
        deleteTile.layer?.cornerRadius = 4
        deleteTile.layer?.cornerCurve = .continuous
        deleteTile.imageScaling = .scaleNone
        deleteTile.image = Self.symbol("xmark", size: 11, weight: .semibold)
        deleteTile.isHidden = true
        deleteTile.onPress = { [weak self] in self?.onDelete() }
        #if os(macOS)
        _ = ArcTooltipAnchorView.attach(to: deleteTile, help: SuggestionDeletion.tooltip)
        #endif
        pill.wantsLayer = true
        pill.layer?.cornerRadius = CommandBarSpaceRow.pillCorner
        pill.layer?.cornerCurve = .continuous
        pillName.lineBreakMode = .byTruncatingTail
        for v in [iconBox, icon, emoji, label, trailing, arrowBox, arrow, deleteTile, pill, pillEmoji, pillName] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// cra://debug?commandBarIcon (#755): "tile=<0|1> tinted=<0|1>", whether the favicon sits on the white tile
    /// and is drawn in the row's colour.
    /// cra://debug?commandBarPill: "lead=<title> tile=<0|1> pill=<emoji> <name> gap=<pt> height=<pt>", or "pill=-".
    var debugPill: String {
        let tile = iconBox.isHidden || icon.isHidden ? 0 : 1
        guard !pill.isHidden else { return "lead=\(label.stringValue) tile=\(tile) pill=-" }
        let titleEnd = label.frame.minX + SidebarText.inset + ceil(label.attributedStringValue.size().width)
        return "lead=\(label.stringValue) tile=\(tile) pill=\(pillEmoji.stringValue) \(pillName.stringValue) gap=\(pill.frame.minX - titleEnd) height=\(pill.frame.height)"
    }

    var debugIcon: String { "tile=\(iconBox.isHidden || icon.isHidden ? 0 : 1) tinted=\(icon.contentTintColor != nil && icon.image?.isTemplate == true ? 1 : 0)" }

    /// `compact`: Arc's address panel from the sidebar (#663), 13 pt titles without their address.
    /// `deletable`: a visited page's row, which shows Arc's ✕ while selected (#779).
    @MainActor func show(_ s: Suggestion, icon image: NSImage?, selected: Bool, highlight: NSColor, otherSpace: String?, dark: Bool, compact: Bool = false,
              deletable: Bool = false) {
        if let o = shown, o.0 == s, o.1 === image, o.2 == selected, o.3 == highlight, o.4 == otherSpace, o.5 == dark, o.6 == compact,
           o.7 == deletable { return }
        shown = (s, image, selected, highlight, otherSpace, dark, compact, deletable)
        layer?.backgroundColor = (selected ? highlight : .clear).cgColor
        // Selection changes all foregrounds too, including when reusable rows keep their content.
        // Arc 1.172.1 live (dark): titles (214,214,214), "Switch to Tab" and URLs (117,117,117), white when selected.
        let ink: NSColor = selected ? .white : (dark ? NSColor(white: 0.84, alpha: 1) : NSColor.black.withAlphaComponent(0.85))
        let secondaryInk = selected ? NSColor.white.withAlphaComponent(0.85) : (dark ? NSColor(white: 0.46, alpha: 1) : NSColor.black.withAlphaComponent(0.40))
        if let image {
            icon.isHidden = false
            emoji.isHidden = true
            iconBox.isHidden = !selected
            // A light, colourless mark (GitHub's white octocat on a dark page) in the row's colour on the white
            // tile, as the arrow is: white on white it was a plain square (#755).
            let mark = selected && FaviconMarks.isLightMark(image)
            icon.image = mark ? FaviconMarks.template(of: image) : image
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.contentTintColor = mark ? highlight.withAlphaComponent(1) : nil
            iconBox.layer?.backgroundColor = NSColor.white.cgColor
        } else if case .switchSpace = s.kind, s.pillName != nil {
            // Arc's "Focus on <space>": the arrow tile where a row's icon goes, the arrow's look on the trailing tile.
            emoji.isHidden = true
            icon.isHidden = false
            iconBox.isHidden = false
            icon.image = Self.symbol("arrow.right", size: 17, weight: .medium)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = selected ? highlight.withAlphaComponent(1) : (dark ? NSColor.white.withAlphaComponent(0.72) : NSColor.labelColor.withAlphaComponent(0.65))
            iconBox.layer?.backgroundColor = (selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        } else {
            if case .command = s.kind {
                iconBox.isHidden = false
                iconBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
            } else {
                iconBox.isHidden = true
            }
            emoji.isHidden = true
            icon.isHidden = false
            icon.image = Self.symbol(s.symbol ?? "globe", size: 14, weight: .medium)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = selected ? .white : ink
        }
        let size: CGFloat = compact ? CGFloat(SidebarAddressPanel.fontSize) : 14
        let spaceName = s.pillName
        if let spaceName {
            // White at 13 % on the selected row (measured); unselected, the tiles' faint fill (not measured).
            pill.layer?.backgroundColor = (selected ? NSColor.white.withAlphaComponent(CommandBarSpaceRow.selectedPillWhite)
                                                    : NSColor.labelColor.withAlphaComponent(0.07)).cgColor
            pillEmoji.stringValue = s.trailing ?? ""
            pillName.font = .systemFont(ofSize: size, weight: .semibold)
            pillName.textColor = ink
            pillName.stringValue = spaceName
        }
        let t = NSMutableAttributedString(string: spaceName == nil ? s.title : CommandBarSpaceRow.lead,
                                          attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: ink])
        if !compact {
            t.append(NSAttributedString(string: Self.detail(s), attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: secondaryInk]))
        }
        label.attributedStringValue = t
        let isTab = s.tabID != nil
        if isTab {
            trailing.font = .systemFont(ofSize: size, weight: .semibold)
            trailing.stringValue = otherSpace ?? "Switch to Tab"
        } else {
            trailing.font = .systemFont(ofSize: 13, weight: .medium)
            // A space's emoji goes in its pill.
            trailing.stringValue = spaceName == nil ? s.trailing ?? "" : ""
        }
        // Arc's "Ask ChatGPT" row has the arrow tile too (#828).
        let arrowed = isTab || s.id == "askChatGPT"
        arrowBox.isHidden = !arrowed
        arrow.isHidden = !arrowed
        trailing.textColor = selected ? .white : secondaryInk
        // Arc: the arrow (189,189,189) on a white-5 % tile; selected, the row's colour on a white tile.
        arrow.contentTintColor = selected ? highlight.withAlphaComponent(1) : (dark ? NSColor.white.withAlphaComponent(0.72) : NSColor.labelColor.withAlphaComponent(0.65))
        arrowBox.layer?.backgroundColor = (selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        deleteTile.isHidden = !(deletable && selected && !isTab)
        // Arc's ✕ is the arrow's tile (the reporter's Arc 1.172 capture: same 24 pt tile, same place, the arrow's
        // unselected look on a hovered row), so on the selected row it takes the arrow's selected look.
        deleteTile.contentTintColor = highlight.withAlphaComponent(1)
        deleteTile.layer?.backgroundColor = NSColor.white.cgColor
        needsLayout = true
    }

    /// cra://debug?commandBarDelete (#779): the ✕'s centre in screen points, nil when the row shows none.
    var deletePoint: NSPoint? {
        guard !isHidden, !deleteTile.isHidden, let window else { return nil }
        let r = window.convertToScreen(deleteTile.convert(deleteTile.bounds, to: nil))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private static func detail(_ s: Suggestion) -> String {
        switch s.kind {
        case .switchToTab, .search, .command, .switchSpace, .moveToSpace, .moveToFolder: return ""
        case .archived: return s.subtitle.isEmpty ? "" : " — \(s.subtitle)"
        default:
            guard let url = s.url else { return "" }
            let human = Suggestion.humanURL(url)
            return human.lowercased() == s.title.lowercased() ? "" : " — \(human)"
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // 10 pt padding, a 24 pt favicon tile, 8 pt to the title, and a 24 pt arrow tile.
        iconBox.frame = NSRect(x: 10, y: (h - 24) / 2, width: 24, height: 24)
        icon.frame = iconBox.frame.insetBy(dx: 4, dy: 4)
        let es = emoji.intrinsicContentSize
        emoji.frame = NSRect(x: 10 + (24 - es.width) / 2, y: (h - es.height) / 2, width: es.width, height: es.height)
        var right = bounds.width - 12
        if !arrowBox.isHidden {
            arrowBox.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            arrow.frame = arrowBox.frame
            right -= 24 + 10
        }
        if !deleteTile.isHidden {
            deleteTile.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            right -= 24 + 10
        }
        if !trailing.stringValue.isEmpty {
            let tw = ceil(trailing.attributedStringValue.size().width)
            let th = trailing.intrinsicContentSize.height
            trailing.frame = NSRect(x: right - tw - SidebarText.inset, y: (h - th) / 2, width: tw + 2 * SidebarText.inset, height: th)
            right -= tw + 14
        } else if !arrowBox.isHidden {
            // The empty label still takes its spacing in the HStack.
            right -= 14
        }
        let x: CGFloat = 10 + 24 + 8
        let ls = label.intrinsicContentSize
        label.frame = NSRect(x: x - SidebarText.inset, y: (h - ls.height) / 2, width: max(0, right - 8 - x) + 2 * SidebarText.inset, height: ls.height)
        // A space's pill, when the row is wide enough for its name's first point (layout runs again on a resize).
        var frames: CommandBarSpaceRow.Frames?
        if shown?.0.pillName != nil {
            let lead = ceil(label.attributedStringValue.size().width)
            // Drawn widths, as the trailing label is measured; the labels' own height.
            let iconSize = CGSize(width: ceil(pillEmoji.attributedStringValue.size().width), height: pillEmoji.intrinsicContentSize.height)
            let nameSize = CGSize(width: ceil(pillName.attributedStringValue.size().width), height: pillName.intrinsicContentSize.height)
            frames = CommandBarSpaceRow.frames(titleEnd: x + lead, iconSize: iconSize, nameSize: nameSize, height: h, maxX: right - 8)
            if let f = frames {
                label.frame.size.width = lead + 2 * SidebarText.inset
                pill.frame = f.pill
                pillEmoji.frame = f.icon.insetBy(dx: -SidebarText.inset, dy: 0)
                pillName.frame = f.name.insetBy(dx: -SidebarText.inset, dy: 0)
            }
        }
        for v in [pill, pillEmoji, pillName] as [NSView] { v.isHidden = frames == nil }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover() }
    override func mouseMoved(with event: NSEvent) { onHover() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

/// Arc's ✕ on a visited page's row (#779): a click (or an accessibility press) deletes the suggestion; the row
/// under it isn't clicked.
final class CommandBarDeleteTile: NSImageView {
    var onPress: () -> Void = {}

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
    #if os(macOS)
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Delete Suggestion" }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
    #endif
}
