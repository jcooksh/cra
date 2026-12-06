#if os(Windows)
import WinHost
import WinSDK

@MainActor
public final class NSStatusBar {
    public static let system = NSStatusBar()
    private var items: [ObjectIdentifier: NSStatusItem] = [:]

    private init() {}

    public func statusItem(withLength _: CGFloat) -> NSStatusItem {
        let item = NSStatusItem()
        items[ObjectIdentifier(item)] = item
        return item
    }

    public func removeStatusItem(_ item: NSStatusItem) {
        guard items.removeValue(forKey: ObjectIdentifier(item)) != nil else { return }
        item.remove()
    }
}

@MainActor
public final class NSStatusItem {
    public static let squareLength: CGFloat = -2
    public var menu: NSMenu?
    public private(set) var button: NSStatusBarButton? = NSStatusBarButton()
    private var window: UnsafeMutableRawPointer?

    fileprivate init() {
        button?.changed = { [weak self] in self?.updateIcon() }
        window = craStatusItemCreate(Unmanaged.passUnretained(self).toOpaque()) { context, window, changed, x, y in
            guard let context, let window else { return }
            let item = Unmanaged<NSStatusItem>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if changed != 0 {
                    item.updateIcon()
                } else {
                    item.menu?.showStatusItemMenu(at: POINT(x: x, y: y), owner: window.assumingMemoryBound(to: HWND__.self))
                }
            }
        }
    }

    fileprivate func remove() {
        menu?.cancelTracking()
        menu = nil
        button = nil
        if let window { craStatusItemDestroy(window) }
        window = nil
    }

    private func updateIcon() {
        guard let window, let button else { return }
        let icon = button.image.flatMap { image in
            NSApplication.makeIcon(image, small: true, tint: image.isTemplate ? craStatusItemForeground() : nil)
        }
        let label = button.toolTip ?? button.accessibilityLabel ?? ""
        Array(label.utf16.prefix(127)).withUnsafeBufferPointer {
            craStatusItemSetIcon(window, icon, $0.baseAddress, $0.count)
        }
    }
}

@MainActor
public final class NSStatusBarButton {
    public var image: NSImage? { didSet { changed?() } }
    public var toolTip: String? { didSet { changed?() } }
    public private(set) var accessibilityLabel: String?
    fileprivate var changed: (() -> Void)?

    fileprivate init() {}

    public func setAccessibilityLabel(_ label: String?) {
        accessibilityLabel = label
        changed?()
    }
}
#endif
