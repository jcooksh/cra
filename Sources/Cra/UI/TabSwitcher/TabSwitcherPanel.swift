import AppKit

/// The switcher's floating window: above the page windows, never key (keys come in
/// through the switcher's event monitor), clicks and hover still reach the cards.
final class TabSwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        #if os(macOS)
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        #endif
    }
}
