import AppKit

enum SidebarText {
    /// NSTextField draws its text this far in from its frame; labels are placed that much
    /// further left so the text lands where SwiftUI's Text put it.
    #if os(Windows)
    static let inset: CGFloat = 0
    #else
    static let inset: CGFloat = 2
    #endif
}

extension NSTextField {
    static func sidebarLabel(size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        #if os(Windows)
        let l = NSTextField(labelWithString: "")
        #else
        let l = SidebarLabel(labelWithString: "")
        l.usesSingleLineMode = true
        l.maximumNumberOfLines = 1
        l.cell?.truncatesLastVisibleLine = true
        #endif
        l.font = .systemFont(ofSize: size, weight: weight)
        l.lineBreakMode = .byTruncatingTail
        return l
    }
}

#if os(macOS)
/// A row's name or subtitle. AppKit asks the view under the pointer whether it takes the click that brings Cra forward,
/// and that is often the label: it answers as the row it sits on does (#1015).
final class SidebarLabel: NSTextField {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        var view = superview
        while let v = view, !(v is SidebarRowView) { view = v.superview }
        return view?.acceptsFirstMouse(for: event) ?? super.acceptsFirstMouse(for: event)
    }
}
#endif
