import AppKit

/// The extension artwork shown at menu size in Extensions and the pinned icon menu.
@MainActor
enum ExtensionMenuIcon {
    static func pinItem(name: String, icon: NSImage?, isPinned: Bool, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
        item.image = image(icon)
        item.state = isPinned ? .on : .off
        return item
    }

    static func image(_ image: NSImage?) -> NSImage? {
        guard let image else { return NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil) }
        let sized = image.copy() as! NSImage
        sized.size = NSSize(width: 16, height: 16)
        return sized
    }
}
