import AppKit

enum FindBarMetrics {
    static let size = NSSize(width: 300, height: 38)
}

/// The find bar's own window, just the bar's size, over the page windows. The
/// page-sized overlay panel can't take key and would swallow every click on the page.
final class FindBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: FindBarMetrics.size),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        #if os(macOS)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        #endif
        isMovable = false
        hidesOnDeactivate = false
    }
}
