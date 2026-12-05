#if os(Windows)
import Foundation
import WinSDK
import WinHost

open class NSMenuItem: NSObject {
    public var title: String
    public var action: Selector?
    public var keyEquivalent: String
    public weak var target: AnyObject?
    public var isEnabled = true
    public private(set) var isSeparatorItem = false
    public fileprivate(set) weak var menu: NSMenu?

    public init(title: String, action: Selector?, keyEquivalent: String) {
        self.title = title
        self.action = action
        self.keyEquivalent = keyEquivalent
        super.init()
    }

    public required init?(coder: NSCoder) { return nil }

    public static func separator() -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.isSeparatorItem = true
        item.isEnabled = false
        return item
    }
}

public final class NSMenu: NSObject {
    @MainActor private static weak var trackingMenu: NSMenu?

    public var title: String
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
        items.append(item)
        item.menu = self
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
        guard item == nil, Self.trackingMenu == nil, !items.isEmpty,
              items.allSatisfy({ $0.keyEquivalent.isEmpty }) else { return false }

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

        let rows = items
        guard let index = track(rows, at: point, owner: owner), rows.indices.contains(index),
              IsWindow(owner) else { return false }
        let selected = rows[index]
        guard selected.menu === self, !selected.isSeparatorItem, selected.isEnabled,
              let target = selected.target, let action = selected.action else { return false }
        return action.perform(on: target)
    }

    @MainActor public func cancelTracking() {
        guard Self.trackingMenu === self else { return }
        _ = EndMenu()
    }

    private static func nativePoint(x: CGFloat, y: CGFloat) -> POINT? {
        guard let screenX = Int32(exactly: x.rounded()), let screenY = Int32(exactly: y.rounded()) else { return nil }
        return POINT(x: screenX, y: screenY)
    }

    @MainActor
    private func track(_ rows: [NSMenuItem], at point: POINT, owner: HWND) -> Int? {
        guard rows.count <= Int(Int32.max), let native = CreatePopupMenu() else { return nil }
        defer { _ = DestroyMenu(native) }
        for (index, item) in rows.enumerated() {
            if item.isSeparatorItem {
                guard AppendMenuW(native, UInt32(MF_SEPARATOR), 0, nil) else { return nil }
                continue
            }
            let enabled = item.isEnabled && (!autoenablesItems || (item.action != nil && item.target != nil))
            let flags = UInt32(MF_STRING | (enabled ? MF_ENABLED : MF_GRAYED))
            // Win32 treats ampersands as access keys and tabs as shortcut alignment.
            let title = item.title.replacingOccurrences(of: "&", with: "&&").replacingOccurrences(of: "\t", with: " ")
            let text = Array(title.utf16) + [0]
            guard (text.withUnsafeBufferPointer { AppendMenuW(native, flags, UINT_PTR(index + 1), $0.baseAddress) }) else {
                return nil
            }
        }
        Self.trackingMenu = self
        defer { Self.trackingMenu = nil }
        let command = craTrackPopupMenu(native, owner, point.x, point.y)
        return command > 0 ? Int(command) - 1 : nil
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
