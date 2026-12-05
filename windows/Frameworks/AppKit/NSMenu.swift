#if os(Windows)
import Foundation
import WinSDK
import WinHost

@MainActor public protocol NSMenuDelegate: AnyObject {
    func menuNeedsUpdate(_ menu: NSMenu)
}

@MainActor public protocol NSMenuItemValidation: AnyObject {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool
}

open class NSMenuItem: NSObject {
    public var title: String
    public var action: Selector?
    public var keyEquivalent: String
    public var keyEquivalentModifierMask: NSEvent.ModifierFlags = .command
    public var isHidden = false
    public var allowsKeyEquivalentWhenHidden = false
    public weak var target: AnyObject?
    public var isEnabled = true
    public var representedObject: Any?
    public var state: NSControl.StateValue = .off
    public private(set) var isSeparatorItem = false
    public fileprivate(set) weak var menu: NSMenu?

    private var attachedSubmenu: NSMenu?
    public var submenu: NSMenu? {
        get { attachedSubmenu }
        set {
            guard newValue !== attachedSubmenu else { return }
            if let child = newValue {
                guard !isSeparatorItem, child.parentItem == nil, menu?.descends(from: child) != true else { return }
            }
            attachedSubmenu?.parentItem = nil
            attachedSubmenu = newValue
            newValue?.parentItem = self
        }
    }

    public init(title: String, action: Selector?, keyEquivalent: String) {
        self.title = title
        self.action = action
        self.keyEquivalent = keyEquivalent
        super.init()
    }

    public override convenience init() { self.init(title: "", action: nil, keyEquivalent: "") }

    public required init?(coder: NSCoder) { return nil }

    public static func separator() -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isSeparatorItem = true
        item.isEnabled = false
        return item
    }
}

public final class NSMenu: NSObject {
    private typealias Selection = (menu: NSMenu, item: NSMenuItem)
    @MainActor private static weak var trackingMenu: NSMenu?
    fileprivate weak var parentItem: NSMenuItem?
    public var supermenu: NSMenu? { parentItem?.menu }

    public var title: String
    public weak var delegate: (any NSMenuDelegate)?
    public var autoenablesItems = true
    public private(set) var items: [NSMenuItem] = []
    public var numberOfItems: Int { items.count }

    public override convenience init() { self.init(title: "") }

    public init(title: String) {
        self.title = title
        super.init()
    }

    public func addItem(_ item: NSMenuItem) {
        guard item.menu == nil else { return }
        if let child = item.submenu, descends(from: child) { return }
        items.append(item)
        item.menu = self
    }

    @discardableResult
    public func addItem(withTitle title: String, action: Selector?, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        addItem(item)
        return item
    }

    public func removeItem(_ item: NSMenuItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        item.menu = nil
    }

    public func removeAllItems() {
        for item in items { item.menu = nil }
        items.removeAll()
    }

    /// Displays an unpositioned popup. A view anchor is in logical view coordinates.
    /// A screen anchor uses the foreground window’s screen coordinate space.
    @MainActor @discardableResult
    public func popUp(positioning item: NSMenuItem?, at location: NSPoint, in view: NSView?) -> Bool {
        guard item == nil, Self.trackingMenu == nil else { return false }

        let owner: HWND
        let point: POINT
        if let view {
            guard let window = view.window, let handle = window.displayHandle else { return false }
            owner = handle.assumingMemoryBound(to: HWND__.self)
            let anchor = view.convert(location, to: nil)
            let scale = window.backingScaleFactor
            guard var client = Self.nativePoint(x: anchor.x * scale, y: (window.frame.height - anchor.y) * scale),
                  ClientToScreen(owner, &client) else { return false }
            point = client
        } else {
            guard let foreground = GetForegroundWindow() else { return false }
            owner = foreground
            let scale = CGFloat(GetDpiForWindow(owner)) / 96
            guard scale > 0, let screen = Self.nativePoint(x: location.x * scale,
                y: CGFloat(GetSystemMetrics(SM_CYSCREEN)) - location.y * scale) else { return false }
            point = screen
        }
        guard GetWindowThreadProcessId(owner, nil) == GetCurrentThreadId(), IsWindowVisible(owner),
              GetForegroundWindow() == owner || SetForegroundWindow(owner) else { return false }

        guard let (menu, selected) = track(at: point, owner: owner), IsWindow(owner),
              selected.menu === menu, selected.submenu == nil, selected.isEnabled,
              menu.descends(from: self, enabledOnly: true),
              let target = selected.target, let action = selected.action else { return false }
        return action.perform(on: target, sender: selected)
    }

    @MainActor public func cancelTracking() {
        guard Self.trackingMenu === self else { return }
        _ = EndMenu()
    }

    private static func nativePoint(x: CGFloat, y: CGFloat) -> POINT? {
        guard let screenX = Int32(exactly: x.rounded()), let screenY = Int32(exactly: y.rounded()) else { return nil }
        return POINT(x: screenX, y: screenY)
    }

    func descends(from root: NSMenu, enabledOnly: Bool = false) -> Bool {
        var current = self
        while current !== root {
            guard let parent = current.parentItem,
                  !enabledOnly || parent.isEnabled, let parentMenu = parent.menu else { return false }
            current = parentMenu
        }
        return true
    }

    @MainActor
    private func track(at point: POINT, owner: HWND) -> Selection? {
        Self.trackingMenu = self
        defer { Self.trackingMenu = nil }
        var commands: [Selection] = []
        guard let native = makeNativeMenu(commands: &commands) else { return nil }
        defer { _ = DestroyMenu(native) }
        guard GetMenuItemCount(native) > 0 else { return nil }

        let command = Int(craTrackPopupMenu(native, owner, point.x, point.y))
        return command > 0 && command <= commands.count ? commands[command - 1] : nil
    }

    @MainActor
    private func makeNativeMenu(commands: inout [Selection]) -> HMENU? {
        delegate?.menuNeedsUpdate(self)
        guard let native = CreatePopupMenu() else { return nil }
        var completed = false
        // A parent HMENU destroys its attached submenus, including on partial construction failure.
        defer { if !completed { _ = DestroyMenu(native) } }
        for item in items where !item.isHidden {
            if item.isSeparatorItem {
                guard AppendMenuW(native, UInt32(MF_SEPARATOR), 0, nil) else { return nil }
                continue
            }
            // Win32 treats ampersands as access keys and tabs as shortcut alignment.
            let text = item.nativeTitle
            if let submenu = item.submenu {
                guard let child = submenu.makeNativeMenu(commands: &commands) else { return nil }
                let enabled = item.isEnabled && !submenu.items.isEmpty
                let flags = UInt32(MF_STRING | MF_POPUP | (enabled ? MF_ENABLED : MF_GRAYED))
                let attached = text.withUnsafeBufferPointer {
                    AppendMenuW(native, flags, UINT_PTR(UInt(bitPattern: child)), $0.baseAddress)
                }
                guard attached else {
                    _ = DestroyMenu(child)
                    return nil
                }
            } else {
                guard commands.count < Int(Int32.max) else { return nil }
                commands.append((self, item))
                let enabled = item.isEnabled && (!autoenablesItems || validatesAction(of: item))
                let flags = UInt32(MF_STRING | (enabled ? MF_ENABLED : MF_GRAYED) | (item.state == .on ? MF_CHECKED : MF_UNCHECKED))
                let appended = text.withUnsafeBufferPointer {
                    AppendMenuW(native, flags, UINT_PTR(commands.count), $0.baseAddress)
                }
                guard appended else { return nil }
            }
        }
        completed = true
        return native
    }

    @MainActor func validatesAction(of item: NSMenuItem) -> Bool {
        guard item.action != nil, let target = item.target else { return false }
        return (target as? any NSMenuItemValidation)?.validateMenuItem(item) ?? true
    }
}

public extension NSEvent {
    @MainActor static var mouseLocation: NSPoint {
        var cursor = POINT()
        guard GetCursorPos(&cursor) else { return .zero }
        let dpi = GetForegroundWindow().map { GetDpiForWindow($0) } ?? GetDpiForSystem()
        let scale = max(1, CGFloat(dpi)) / 96
        return NSPoint(x: CGFloat(cursor.x) / scale, y: (CGFloat(GetSystemMetrics(SM_CYSCREEN)) - CGFloat(cursor.y)) / scale)
    }
}
#endif
