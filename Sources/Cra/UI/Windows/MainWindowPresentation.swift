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
}
