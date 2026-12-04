import Foundation

/// Mutations shared by the AppKit store and the Windows desktop shell.
public enum SidebarEdits {
    public static func newSpace(title: String, emoji: String, theme: SpaceTheme, now: Date,
                                symbol: String? = nil, iconImage: Data? = nil) -> (space: Space, containers: [SidebarItem]) {
        let id = UUID()
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        let space = Space(id: id, title: title, emoji: emoji, theme: theme, favoritesContainerID: favorites.id,
                          pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: now,
                          symbol: symbol, iconImage: iconImage)
        return (space, [favorites, pinned, today])
    }

    public static func newTab(url: String, title: String, parent: UUID, previous: UUID?, referrer: UUID? = nil,
                              selected: Bool, now: Date) -> SidebarItem {
        var item = SidebarItem.tab(url, title: title, parent: parent)
        var tab = TabData(url: url, title: title)
        tab.activeTabBeforeCreationID = previous
        tab.referrerID = referrer
        if !selected { tab.timeLastActiveAt = now }
        item.isUnread = !selected
        item.data = .tab(tab)
        return item
    }

    public static func restoreIndex(_ entry: ArchivedItem, insideFolder: Bool, inPlace: Bool,
                                    spaceID: UUID, childCount: Int) -> Int {
        let place: Int? = insideFolder ? entry.sourceIndex ?? 0
            : inPlace && entry.sourceFolderID == nil && entry.sourceSpaceID == spaceID ? entry.sourceIndex : nil
        return place.map { min(max(0, $0), childCount) } ?? (entry.wasPinned ? childCount : 0)
    }

    public static func archiveIndex(_ id: UUID, parent: SidebarItem?, space: Space?, pinned: Bool) -> Int? {
        guard let parent else { return nil }
        let home = space.map { pinned ? $0.pinnedContainerID : $0.todayContainerID }
        guard parent.isFolder || parent.id == home else { return nil }
        return parent.children.firstIndex(of: id)
    }
}

extension TabData {
    /// A new pane keeps its first address as home; a loaded pin keeps the one it was pinned with.
    public mutating func noteNavigation(to address: String?, pinned: Bool) {
        guard let address, !address.isEmpty, address != "about:blank" else { return }
        url = address
        if !pinned || savedURL.isEmpty || savedURL == "about:blank" { savedURL = address }
        faviconKey = FaviconKey.key(after: faviconKey, goingTo: address)
    }
}
