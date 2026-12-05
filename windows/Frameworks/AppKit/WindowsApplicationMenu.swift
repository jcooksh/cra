#if os(Windows)
import Foundation
import WinSDK

extension NSMenuItem {
    var nativeTitle: [UInt16] {
        let escaped = title.replacingOccurrences(of: "&", with: "&&").replacingOccurrences(of: "\t", with: " ")
        return Array(escaped.utf16) + [0]
    }
}

@MainActor
final class WindowsApplicationMenu {
    private struct Branch {
        let source: NSMenu
        var rows: [NSMenuItem] = []
        var children: [HMENU] = []
    }

    let handle: HMENU
    private let source: NSMenu
    private var branches: [HMENU: Branch] = [:]
    private var ownsMenu = true
    private var refreshing = false

    init?(_ source: NSMenu) {
        guard let handle = CreateMenu() else { return nil }
        self.handle = handle
        self.source = source
        guard populate(handle, source: source, validate: false) else { return nil }
    }

    deinit {
        if ownsMenu { _ = DestroyMenu(handle) }
    }

    func attachedWindowDestroyed() { ownsMenu = false }

    func refresh(_ handle: HMENU) -> Bool {
        guard !refreshing, let branch = branches[handle], branch.source.descends(from: source) else { return false }
        refreshing = true
        defer { refreshing = false }
        forget(handle)
        while GetMenuItemCount(handle) > 0 {
            guard DeleteMenu(handle, 0, UInt32(MF_BYPOSITION)) else { return false }
        }
        _ = populate(handle, source: branch.source, validate: true)
        return true
    }

    func perform(_ handle: HMENU, at index: Int, window: NSWindow) -> Bool {
        guard let branch = branches[handle], branch.rows.indices.contains(index),
              branch.source.descends(from: source, enabledOnly: true) else { return false }
        return branch.source.perform(branch.rows[index], window: window)
    }

    private func forget(_ handle: HMENU) {
        guard let branch = branches.removeValue(forKey: handle) else { return }
        for child in branch.children { forget(child) }
    }

    private func populate(_ handle: HMENU, source: NSMenu, validate: Bool) -> Bool {
        var info = MENUINFO()
        info.cbSize = DWORD(MemoryLayout<MENUINFO>.size)
        info.fMask = DWORD(MIM_STYLE)
        info.dwStyle = DWORD(MNS_NOTIFYBYPOS)
        guard SetMenuInfo(handle, &info) else { return false }
        if validate { source.update() }
        var branch = Branch(source: source)
        defer { branches[handle] = branch }

        for item in source.items {
            if item.isSeparatorItem {
                if item.isHidden { continue }
                guard AppendMenuW(handle, UInt32(MF_SEPARATOR), 0, nil) else { return false }
            } else if let submenu = item.submenu {
                if item.isHidden { continue }
                guard let child = CreatePopupMenu() else { return false }
                let flags = UInt32(MF_STRING | MF_POPUP | (item.isEnabled ? MF_ENABLED : MF_GRAYED))
                guard populate(child, source: submenu, validate: false),
                      item.nativeTitle.withUnsafeBufferPointer({
                          AppendMenuW(handle, flags, UINT_PTR(UInt(bitPattern: child)), $0.baseAddress)
                      }) else {
                    forget(child)
                    _ = DestroyMenu(child)
                    return false
                }
                branch.children.append(child)
            } else {
                if item.isHidden { continue }
                let enabled = item.isEnabled
                let flags = UInt32(MF_STRING | (enabled ? MF_ENABLED : MF_GRAYED) |
                                   (item.state == .on ? MF_CHECKED : MF_UNCHECKED))
                guard item.nativeTitle.withUnsafeBufferPointer({ AppendMenuW(handle, flags, 0, $0.baseAddress) }) else {
                    return false
                }
            }
            branch.rows.append(item)
        }
        return true
    }
}
#endif
