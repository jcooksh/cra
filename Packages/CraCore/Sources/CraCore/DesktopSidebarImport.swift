import Foundation

extension DesktopSidebar {
    public enum ImportError: LocalizedError {
        case unreadableBookmarks, unreadableArc

        public var errorDescription: String? {
            switch self {
            case .unreadableBookmarks: return "Could not read any bookmarks from the selected file."
            case .unreadableArc: return "Could not read any Arc spaces from the selected file."
            }
        }
    }

    @discardableResult
    public func importBookmarksHTML(_ data: Data) throws -> Int {
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.unreadableBookmarks
        }
        let source = BookmarksHTML.read(html: html, barLeads: true)
        let items = source.favorites + source.folders
        guard !items.isEmpty else { throw ImportError.unreadableBookmarks }
        return importOutline(items, into: activeSpace.pinnedContainerID)
    }

    @discardableResult
    public func importChromiumContents(bookmarks: Data?, accountBookmarks: Data? = nil, session: Data? = nil) -> Int {
        let space = activeSpace
        var count = 0
        for file in [bookmarks, accountBookmarks].compactMap({ $0 }) {
            let tree = ChromiumImportData.bookmarks(file)
            let other = tree.other.isEmpty ? [] : [ImportOutlineItem(title: "Other Bookmarks", children: tree.other)]
            count += importOutline(tree.bar + other, into: space.pinnedContainerID)
        }
        if let session { count += importOutline(ChromiumImportData.parseSession(session), into: space.todayContainerID) }
        return count
    }

    @discardableResult
    public func importArc(sidebar: Data, archive: Data? = nil) throws -> Int {
        guard let source = try ArcSidebarReader.spaces(from: sidebar), !source.isEmpty else { throw ImportError.unreadableArc }
        let initialSpace = activeSpace.id
        var spaceByArcID: [String: UUID] = [:]
        var profiles: [String: UUID] = [:]
        var count = 0
        for arc in source {
            let profile: UUID? = ImportProfileMap.arcProfileFolder(arc.metadata["profile"]).map { name in
                if let id = profiles[name] { return id }
                let label = "Arc " + name
                let profile = document.profiles?.first { $0.name == label } ?? addProfile(name: label)
                profiles[name] = profile.id
                return profile.id
            }
            let icon = ArcSpaceIcon.icon((arc.metadata["customInfo"] as? [String: Any])?["iconType"] as? [String: Any],
                                        symbolExists: { _ in false })
            let space = orderedSpaces.first { $0.title == arc.title && $0.profileID == profile }
                ?? makeSpace(title: arc.title, emoji: icon.emoji, theme: ArcThemeImport.theme(from: arc.metadata), profileID: profile)
            spaceByArcID[arc.id] = space.id
            count += importArcItems(arc.favorites.flatMap(\.items), into: space.favoritesContainerID)
            count += importArcItems(arc.pinned, into: space.pinnedContainerID)
            count += importArcItems(arc.today, into: space.todayContainerID)
        }
        for archived in ArcSidebarReader.archive(from: archive).items where canOpenImportedAddress(archived.url) {
            var tab = SidebarItem.tab(archived.url, title: archived.pageTitle, parent: nil)
            tab.title = archived.customTitle
            appendImportedArchive(ArchivedItem(archivedAt: archived.archivedAt, reason: archived.auto ? .auto : .manual,
                                               sourceSpaceID: archived.spaceID.flatMap { spaceByArcID[$0] }, wasPinned: false, item: tab))
        }
        selectSpace(initialSpace)
        return count
    }

    private func importOutline(_ outline: [ImportOutlineItem], into parent: UUID, depth: Int = 0) -> Int {
        guard depth < 96 else { return 0 }
        var imported = 0
        let current = children(of: parent)
        var seen = Set(current.compactMap { $0.tab?.savedURL })
        for entry in outline {
            if let url = entry.url {
                guard canOpenImportedAddress(url), seen.insert(url).inserted,
                      let tab = addTab(url: url, title: entry.title, parent: parent) else { continue }
                if isPinned(tab.id), !entry.title.isEmpty { renameItem(tab.id, title: entry.title) }
                imported += 1
            } else if let folder = existingOrNewFolder(entry.title, in: parent) {
                imported += importOutline(entry.children, into: folder, depth: depth + 1)
            }
        }
        return imported
    }

    private func importArcItems(_ outline: [ArcSidebarReader.Item], into parent: UUID, depth: Int = 0) -> Int {
        guard depth < 96 else { return 0 }
        var imported = 0
        var seen = Set(children(of: parent).flatMap { $0.isSplit ? children(of: $0.id) : [$0] }.compactMap { $0.tab?.savedURL })
        for entry in outline {
            if let url = entry.url {
                guard canOpenImportedAddress(url), seen.insert(url).inserted,
                      let tab = addTab(url: url, title: entry.pageTitle, parent: parent) else { continue }
                if let title = entry.customTitle { renameItem(tab.id, title: title) }
                imported += 1
            } else if let split = entry.split {
                let before = Set(children(of: parent).map(\.id))
                imported += importArcItems(entry.children, into: parent, depth: depth + 1)
                let panes = children(of: parent).filter { $0.isTab && !before.contains($0.id) }
                if panes.count == 2 {
                    splitTabs(panes[0].id, panes[1].id, orientation: split.vertical ? .vertical : .horizontal)
                }
            } else if let folder = existingOrNewFolder(entry.customTitle ?? entry.pageTitle, in: parent) {
                imported += importArcItems(entry.children, into: folder, depth: depth + 1)
            }
        }
        return imported
    }

    private func existingOrNewFolder(_ title: String, in parent: UUID) -> UUID? {
        children(of: parent).first { $0.isFolder && $0.title == title }?.id ?? makeFolder(title: title, parent: parent)?.id
    }

    /// Opening imported browser commands, bookmarklets or file paths requires their own shell action.
    private func canOpenImportedAddress(_ address: String) -> Bool {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }
}
