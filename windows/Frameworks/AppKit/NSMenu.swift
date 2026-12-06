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
    fileprivate var hasExplicitTarget = false
    public weak var target: AnyObject? {
        didSet { hasExplicitTarget = target != nil }
    }
    fileprivate var explicitlyEnabled = true
    fileprivate var validationAllowsAction = true
    public var isEnabled: Bool {
        get { explicitlyEnabled && (menu?.autoenablesItems != true || validationAllowsAction) }
        set { explicitlyEnabled = newValue }
    }
    private var storedIndentation = 0
    public var indentationLevel: Int {
        get { storedIndentation }
        set {
            precondition(newValue >= 0, "A menu item cannot have negative indentation")
            storedIndentation = min(newValue, 15)
        }
    }
    public var representedObject: Any?
    public var image: NSImage?
    public var toolTip: String?
    public var isAlternate = false
    public var view: NSView? {
        didSet {
            if oldValue?.enclosingMenuItem === self { oldValue?.enclosingMenuItem = nil }
            view?.enclosingMenuItem = self
        }
    }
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
    public static let didBeginTrackingNotification = Notification.Name("NSMenuDidBeginTrackingNotification")
    public static let didEndTrackingNotification = Notification.Name("NSMenuDidEndTrackingNotification")
    private typealias Selection = (menu: NSMenu, item: NSMenuItem)
    @MainActor private static weak var trackingMenu: NSMenu?
    fileprivate weak var parentItem: NSMenuItem?
    public var supermenu: NSMenu? { parentItem?.menu }

    public var title: String
    public var appearance: NSAppearance?
    public weak var delegate: (any NSMenuDelegate)?
    public var autoenablesItems = true
    @MainActor private var updating = false
    @MainActor private var performingEquivalent = false
    public private(set) var items: [NSMenuItem] = []
    public var numberOfItems: Int { items.count }
    public var size: NSSize {
        let visible = items.filter { !$0.isHidden }
        let height = visible.reduce(CGFloat(8)) { total, item in
            if let view = item.view { return total + view.frame.height }
            return total + (item.isSeparatorItem ? 9 : 22)
        }
        return NSSize(width: 200, height: height)
    }

    private var rootMenu: NSMenu {
        var root = self
        while let parent = root.supermenu { root = parent }
        return root
    }

    public override convenience init() { self.init(title: "") }

    public init(title: String) {
        self.title = title
        super.init()
    }

    public func addItem(_ item: NSMenuItem) {
        guard item.menu == nil else { return }
        if let child = item.submenu, descends(from: child) { return }
        items.append(item)
        item.validationAllowsAction = true
        item.menu = self
    }

    @discardableResult
    public func addItem(withTitle title: String, action: Selector?, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        addItem(item)
        return item
    }

    public func index(of item: NSMenuItem) -> Int {
        items.firstIndex { $0 === item } ?? -1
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
    /// A screen anchor uses the logical desktop coordinate space.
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
            let anchor = NSRect(origin: location, size: NSSize(width: 1, height: 1))
            guard let screen = NSScreen.screen(forFrame: anchor, preferring: NSScreen.screen(for: foreground)) else { return false }
            let native = screen.nativePoint(fromLogical: location)
            guard let converted = Self.nativePoint(x: native.x, y: native.y) else { return false }
            point = converted
        }
        guard GetWindowThreadProcessId(owner, nil) == GetCurrentThreadId(), IsWindowVisible(owner),
              GetForegroundWindow() == owner || SetForegroundWindow(owner) else { return false }

        guard let (menu, selected) = track(at: point, owner: owner), IsWindow(owner),
              menu.descends(from: self, enabledOnly: true) else { return false }
        return menu.perform(selected, window: view?.window)
    }

    @MainActor public static func popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
        guard let window = event.window, view.window === window else { return }
        _ = menu.popUp(positioning: nil, at: view.convert(event.locationInWindow, from: nil), in: view)
    }

    @MainActor
    func showStatusItemMenu(at point: POINT, owner: HWND) {
        guard Self.trackingMenu == nil, GetWindowThreadProcessId(owner, nil) == GetCurrentThreadId() else { return }
        let window = NSApplication.shared.keyWindow
        // Explorer forwards the tray gesture to a hidden top-level owner window.
        _ = SetForegroundWindow(owner)
        let selection = track(at: point, owner: owner)
        guard IsWindow(owner) else { return }
        // Win32 requires a posted message after a notification-area menu tracks.
        _ = PostMessageW(owner, UINT(WM_NULL), 0, 0)
        if let (menu, item) = selection, menu.descends(from: self, enabledOnly: true) {
            menu.perform(item, window: window)
        } else if GetForegroundWindow() == owner {
            craStatusItemRestoreFocus(owner)
        }
    }

    @MainActor public func cancelTracking() {
        guard Self.trackingMenu === self else { return }
        _ = EndMenu()
    }

    @MainActor public func cancelTrackingWithoutAnimation() {
        cancelTracking()
    }

    private static func nativePoint(x: CGFloat, y: CGFloat) -> POINT? {
        guard let screenX = Int32(exactly: x.rounded()), let screenY = Int32(exactly: y.rounded()) else { return nil }
        return POINT(x: screenX, y: screenY)
    }

    func descends(from root: NSMenu, enabledOnly: Bool = false) -> Bool {
        var current = self
        while current !== root {
            guard let parent = current.parentItem,
                  !enabledOnly || (parent.isEnabled && !parent.isHidden), let parentMenu = parent.menu else { return false }
            current = parentMenu
        }
        return true
    }

    @MainActor
    private func track(at point: POINT, owner: HWND) -> Selection? {
        Self.trackingMenu = self
        defer { Self.trackingMenu = nil }
        var commands: [Selection] = []
        let images = WindowsMenuImages(dpi: GetDpiForWindow(owner))
        defer { images.release() }
        guard let native = makeNativeMenu(commands: &commands, images: images) else { return nil }
        defer { _ = DestroyMenu(native) }
        guard GetMenuItemCount(native) > 0 else { return nil }

        let command = Int(craTrackPopupMenu(native, owner, point.x, point.y))
        return command > 0 && command <= commands.count ? commands[command - 1] : nil
    }

    @MainActor
    private func makeNativeMenu(commands: inout [Selection], images: WindowsMenuImages) -> HMENU? {
        update()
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
            let enabled: Bool
            if let submenu = item.submenu {
                guard let child = submenu.makeNativeMenu(commands: &commands, images: images) else { return nil }
                enabled = item.isEnabled && !submenu.items.isEmpty
                let flags = UInt32(MF_STRING | MF_POPUP | (enabled ? MF_ENABLED : MF_GRAYED) |
                                   (item.state == .on ? MF_CHECKED : MF_UNCHECKED))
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
                enabled = item.isEnabled
                let flags = UInt32(MF_STRING | (enabled ? MF_ENABLED : MF_GRAYED) | (item.state == .on ? MF_CHECKED : MF_UNCHECKED))
                let appended = text.withUnsafeBufferPointer {
                    AppendMenuW(native, flags, UINT_PTR(commands.count), $0.baseAddress)
                }
                guard appended else { return nil }
            }
            images.set(item.image, enabled: enabled, in: native, at: GetMenuItemCount(native) - 1)
        }
        completed = true
        return native
    }

    @MainActor public func update() {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        delegate?.menuNeedsUpdate(self)
        let window = NSApplication.shared.currentEvent?.window ?? NSApplication.shared.keyWindow
        for item in items where item.submenu == nil && !item.isSeparatorItem && !item.isHidden {
            _ = validate(item, target: resolveTarget(of: item, window: window))
        }
    }

    @MainActor @discardableResult
    public func performActionForItem(at index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        return perform(items[index], window: NSApplication.shared.currentEvent?.window)
    }

    @MainActor public func performKeyEquivalent(with event: NSEvent) -> Bool {
        performKeyEquivalent(with: event, matching: nil)
    }

    @MainActor public func performKeyEquivalent(with event: NSEvent, matching item: NSMenuItem?) -> Bool {
        guard event.type == .keyDown else { return false }
        let keys = [event.nativeMenuKey, event.charactersIgnoringModifiers, event.characters]
            .compactMap { $0?.lowercased() }
        guard keys.contains(where: { !$0.isEmpty }) else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        return NSApplication.shared.withCurrentEvent(event) {
            performEquivalent(keys: keys, modifiers: modifiers, window: event.window, root: rootMenu, matching: item)
        }
    }

    @MainActor private func performEquivalent(keys: [String], modifiers: NSEvent.ModifierFlags,
                                               window: NSWindow?, root: NSMenu, matching candidate: NSMenuItem?) -> Bool {
        guard !performingEquivalent, !updating, descends(from: root, enabledOnly: true) else { return false }
        performingEquivalent = true
        defer { performingEquivalent = false }
        if candidate == nil, let delegate {
            updating = true
            delegate.menuNeedsUpdate(self)
            updating = false
        }
        guard descends(from: root, enabledOnly: true) else { return false }
        for item in items where item.menu === self && item.explicitlyEnabled && (candidate == nil || candidate === item) {
            if let submenu = item.submenu {
                if !item.isHidden, submenu.performEquivalent(keys: keys, modifiers: modifiers, window: window, root: root, matching: nil) { return true }
                continue
            }
            let key = item.keyEquivalent.lowercased()
            guard !key.isEmpty, keys.contains(key) else { continue }
            var mask = item.keyEquivalentModifierMask
            if key != item.keyEquivalent { mask.insert(.shift) }
            if mask == modifiers, perform(item, window: window, allowHidden: item.allowsKeyEquivalentWhenHidden) {
                return true
            }
        }
        return false
    }

    @MainActor @discardableResult
    func perform(_ item: NSMenuItem, window: NSWindow?, allowHidden: Bool = false) -> Bool {
        let root = rootMenu
        guard item.menu === self, !item.isSeparatorItem, item.submenu == nil, item.explicitlyEnabled,
              !item.isHidden || allowHidden, descends(from: root, enabledOnly: true),
              let action = item.action, let target = resolveTarget(of: item, window: window),
              validate(item, target: target), descends(from: root, enabledOnly: true),
              item.menu === self, item.isEnabled, item.submenu == nil,
              !item.isHidden || (allowHidden && item.allowsKeyEquivalentWhenHidden),
              resolveTarget(of: item, window: window) === target else { return false }
        return action.dispatch(to: target, sender: item)
    }

    @MainActor private func validate(_ item: NSMenuItem, target: AnyObject?) -> Bool {
        if !autoenablesItems { return item.explicitlyEnabled }
        guard item.menu === self else { return false }
        let valid = target.map { ($0 as? any NSMenuItemValidation)?.validateMenuItem(item) ?? true } ?? false
        guard item.menu === self else { return false }
        item.validationAllowsAction = valid
        return valid && item.explicitlyEnabled
    }

    @MainActor private func resolveTarget(of item: NSMenuItem, window: NSWindow?) -> AnyObject? {
        guard let action = item.action else { return nil }
        if item.hasExplicitTarget {
            guard let target = item.target, action.canDispatch(to: target, sender: item) else { return nil }
            return target
        }
        return NSApplication.shared.actionTarget(action, window: window, sender: item)
    }
}

public extension NSApplication {
    @discardableResult
    func sendAction(_ action: Selector, to target: AnyObject?, from sender: Any?) -> Bool {
        let object = sender.map { $0 as AnyObject }
        guard let receiver = target ?? actionTarget(action, window: nil, sender: object),
              action.canDispatch(to: receiver, sender: object) else { return false }
        return action.dispatch(to: receiver, sender: object)
    }

    fileprivate func actionTarget(_ action: Selector, window: NSWindow?, sender: AnyObject?) -> AnyObject? {
        let targetWindow = window ?? keyWindow ?? mainWindow
        var responder = targetWindow?.firstResponder
        var visited = Set<ObjectIdentifier>()
        while let current = responder, visited.insert(ObjectIdentifier(current)).inserted {
            if action.canDispatch(to: current, sender: sender) { return current }
            responder = current.nextResponder
        }
        let candidates: [AnyObject?] = [targetWindow?.windowController, targetWindow?.delegate, self, delegate]
        for target in candidates {
            if let target, action.canDispatch(to: target, sender: sender) { return target }
        }
        return nil
    }
}

public extension NSEvent {
    static var pressedMouseButtons: Int { Int(craPressedMouseButtons()) }
    static var modifierFlags: ModifierFlags { ModifierFlags(rawValue: UInt(craCurrentInputModifiers())) }
    static var doubleClickInterval: TimeInterval { TimeInterval(GetDoubleClickTime()) / 1000 }

    @MainActor static var mouseLocation: NSPoint {
        var cursor = POINT()
        guard GetCursorPos(&cursor), let screen = NSScreen.screen(atNative: cursor) else { return .zero }
        return screen.logicalPoint(fromNative: cursor)
    }
}
#endif
