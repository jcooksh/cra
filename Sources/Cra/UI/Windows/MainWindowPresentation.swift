import AppKit

enum MainWindowPresentation {
    @MainActor static func configure(_ window: NSWindow) {
        #if os(macOS)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        #endif
        window.minSize = NSSize(width: 640, height: 420)
        window.title = "Cra"
    }

    @MainActor static func install(_ content: NSView, background: NSColor, in window: NSWindow) {
        window.contentView = content
        // Tab (with Full Keyboard Access) goes through the views there are now: toolbars come and go with
        // the cards, and their buttons with the page (ToolbarKeyboard).
        window.autorecalculatesKeyViewLoop = true
        window.backgroundColor = background
    }
}
