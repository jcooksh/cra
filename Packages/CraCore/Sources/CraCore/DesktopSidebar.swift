import Foundation

/// The native desktop shell's workspace, using Cra's original sidebar tree and archive records.
/// The shell owns page lifetime and can report which tabs still have live engine views.
public final class DesktopSidebar {
    private var base: SidebarDocument
    private var items: [UUID: SidebarItem]
    private var focus: UUID
    private var selection: [UUID: UUID]
    private var previous: UUID?
    private var shown = ShownTabs<UUID>()
    private var closedPinned: [(id: UUID, date: Date)] = []

    public private(set) var archive: [ArchivedItem]
    public var hasPage: ((UUID) -> Bool)?

    public var document: SidebarDocument {
        var document = base
        document.items = items.values.sorted { $0.id.uuidString < $1.id.uuidString }
        return document
    }

    public var orderedSpaces: [Space] {
        let spaces = Dictionary(base.spaces.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        return base.spaceOrder.compactMap { spaces[$0] }
    }

    public var activeSpace: Space { base.spaces.first { $0.id == focus } ?? base.spaces[0] }
    public var selectedTab: SidebarItem? { selection[focus].flatMap { items[$0] } }
    public var selectedSplit: SidebarItem? {
        guard let parentID = selectedTab?.parentID, let parent = items[parentID], parent.isSplit else { return nil }
        return parent
    }

    private struct Selection: Codable {
        var space: UUID
        var tabs: [UUID: UUID]
    }

    public init(document: SidebarDocument = .fresh(), archive: [ArchivedItem] = [], focusedSpace: UUID? = nil,
                selectedTabs: [UUID: UUID] = [:]) {
        var document = document
        if document.spaces.isEmpty { document = .fresh() }
        let validIDs = Set(document.spaces.map(\.id))
        var seen = Set<UUID>()
        document.spaceOrder = (document.spaceOrder + document.spaces.map(\.id)).filter { validIDs.contains($0) && seen.insert($0).inserted }
        base = document
        items = Dictionary(document.items.map { ($0.id, $0) }, uniquingKeysWith: { _, later in later })
        base.items = []
        focus = focusedSpace.flatMap { validIDs.contains($0) ? $0 : nil } ?? document.spaceOrder[0]
        selection = [:]
        self.archive = archive
        for space in document.spaces {
            for (id, kind) in [(space.favoritesContainerID, ContainerKind.favorites(spaceID: space.id)),
                               (space.pinnedContainerID, .pinned(spaceID: space.id)),
                               (space.todayContainerID, .today(spaceID: space.id))] where items[id]?.container == nil {
                items[id] = SidebarItem.container(kind, id: id)
            }
        }
        for (space, tab) in selectedTabs where validIDs.contains(space) && items[tab]?.isTab == true && belongs(tab, to: space) {
            selection[space] = tab
        }
    }

    public convenience init(directory: URL) throws {
        let manager = FileManager.default
        let sidebar = directory.appendingPathComponent("sidebar.json")
        if !manager.fileExists(atPath: sidebar.path), let legacy = try LegacyWindowsSidebarMigration.read(from: directory) {
            let workspace = DesktopSidebar(document: legacy.document, archive: legacy.archive,
                                           focusedSpace: legacy.focusedSpace, selectedTabs: legacy.selectedTabs)
            try workspace.installMigration(in: directory)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        func load<T: Decodable>(_ file: String, fallback: @autoclosure () -> T) throws -> T {
            let url = directory.appendingPathComponent(file)
            guard manager.fileExists(atPath: url.path) else { return fallback() }
            return try decoder.decode(T.self, from: Data(contentsOf: url))
        }
        let document: SidebarDocument = try load("sidebar.json", fallback: .fresh())
        let archive: [ArchivedItem] = try load("archive.json", fallback: [])
        let saved: Selection = try load("desktop-selection.json", fallback: Selection(space: document.spaceOrder.first ?? UUID(), tabs: [:]))
        self.init(document: document, archive: archive, focusedSpace: saved.space, selectedTabs: saved.tabs)
    }

    public func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try writeFiles(to: directory)
    }

    private func installMigration(in directory: URL) throws {
        let manager = FileManager.default
        let sidebar = directory.appendingPathComponent("sidebar.json")
        let stage = directory.appendingPathComponent(".cra-migration-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        try writeFiles(to: stage)

        // Commit the sidebar last. A relaunch can retry an interrupted conversion, and a workspace
        // copied into place while the migration ran always keeps its canonical files.
        for name in ["archive.json", "desktop-selection.json", "sidebar.json"] {
            if manager.fileExists(atPath: sidebar.path) { return }
            let destination = directory.appendingPathComponent(name)
            guard !manager.fileExists(atPath: destination.path) else { continue }
            do {
                try manager.moveItem(at: stage.appendingPathComponent(name), to: destination)
            } catch {
                guard manager.fileExists(atPath: destination.path) else { throw error }
            }
        }
    }

    private func writeFiles(to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        func write<T: Encodable>(_ value: T, name: String) throws {
            let data = try encoder.encode(value)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        try write(document, name: "sidebar.json")
        try write(archive, name: "archive.json")
        try write(Selection(space: focus, tabs: selection), name: "desktop-selection.json")
    }

    public func item(_ id: UUID) -> SidebarItem? { items[id] }

    public func children(of id: UUID) -> [SidebarItem] {
        (items[id]?.children ?? []).compactMap { items[$0] }
    }

    public func tabs(in spaceID: UUID? = nil) -> [SidebarItem] {
        guard let space = base.spaces.first(where: { $0.id == (spaceID ?? focus) }) else { return [] }
        return tabItems(below: space.favoritesContainerID) + tabItems(below: space.pinnedContainerID) + tabItems(below: space.todayContainerID)
    }

    public func isPinned(_ id: UUID) -> Bool {
        switch root(of: id)?.container {
        case .favorites, .pinned: return true
        default: return false
        }
    }

    public func isFavorite(_ id: UUID) -> Bool {
        if case .favorites = root(of: id)?.container { return true }
        return false
    }

    @discardableResult
    public func makeSpace(title: String) -> Space {
        makeSpace(title: title, emoji: "", theme: nil, profileID: nil)
    }

    @discardableResult
    public func makeSpace(title: String, emoji: String, theme: SpaceTheme?, profileID: UUID?) -> Space {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let theme = theme ?? SpaceTheme.presets[base.spaceOrder.count % SpaceTheme.presets.count]
        var built = SidebarEdits.newSpace(title: title.isEmpty ? "Space" : title, emoji: emoji, theme: theme, now: Date())
        built.space.profileID = profileID
        for item in built.containers { items[item.id] = item }
        base.spaces.append(built.space)
        base.spaceOrder.append(built.space.id)
        selectSpace(built.space.id)
        return built.space
    }

    public func addProfile(name: String) -> BrowserProfile {
        let profile = BrowserProfile(id: UUID(), name: name)
        if base.profiles == nil { base.profiles = [] }
        base.profiles?.append(profile)
        return profile
    }

    public func renameSpace(_ id: UUID, title: String) {
        guard let index = base.spaces.firstIndex(where: { $0.id == id }) else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { base.spaces[index].rename(to: name) }
    }

    @discardableResult
    public func makeFolder(title: String, parent: UUID? = nil) -> SidebarItem? {
        let parent = parent ?? activeSpace.pinnedContainerID
        guard let container = items[parent], container.container != nil || container.isFolder else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = SidebarItem.folder(name.isEmpty ? "Folder" : name, parent: parent)
        insert(folder, into: parent, at: nil)
        return items[folder.id]
    }

    public func renameItem(_ id: UUID, title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        items[id]?.title = name.isEmpty ? nil : name
    }

    /// Removing a folder keeps its rows at the same location in the parent list.
    public func dissolveFolder(_ id: UUID) {
        guard let item = items[id], item.isFolder, let parent = item.parentID,
              let slot = items[parent]?.children.firstIndex(of: id) else { return }
        detach(id)
        for (offset, child) in children(of: id).enumerated() { insert(child, into: parent, at: slot + offset) }
        items[id] = nil
    }

    @discardableResult
    public func addTab(url: String, title: String, parent: UUID, selected: Bool = false) -> SidebarItem? {
        guard let container = items[parent], container.container != nil || container.isFolder else { return nil }
        let tab = SidebarEdits.newTab(url: url, title: title, parent: parent, previous: selectedTab?.id, selected: selected, now: Date())
        insert(tab, into: parent, at: nil)
        if selected { selectTab(tab.id) }
        return items[tab.id]
    }

    @discardableResult
    public func openTab(url: String, title: String = "") -> SidebarItem {
        let parent = activeSpace.todayContainerID
        let tab = SidebarEdits.newTab(url: url, title: title, parent: parent, previous: selectedTab?.id, selected: true, now: Date())
        insert(tab, into: parent, at: 0)
        selectTab(tab.id)
        return items[tab.id] ?? tab
    }

    public func selectSpace(_ id: UUID) {
        guard id != focus, base.spaceOrder.contains(id) else { return }
        if let current = selectedTab?.id { previous = current; shown.left(current) }
        focus = id
    }

    public func selectTab(_ id: UUID) {
        guard var item = items[id], var tab = item.tab, let container = root(of: id),
              let space = base.spaces.first(where: { $0.id == focus && belongs(id, to: $0.id) })
                ?? base.spaces.first(where: { $0.id == container.container?.spaceID }) else { return }
        if let current = selectedTab?.id, current != id {
            previous = current
            shown.left(current)
        }
        focus = space.id
        selection[focus] = id
        tab.timeLastActiveAt = Date()
        item.data = .tab(tab)
        item.isUnread = false
        items[id] = item
        closedPinned.removeAll { $0.id == id }
        if let splitID = item.parentID, var split = items[splitID]?.split {
            split.focusTabID = id
            items[splitID]?.data = .split(split)
        }
    }

    public func setPinned(_ id: UUID, _ pinned: Bool) {
        let row = items[id]?.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil } ?? id
        guard let space = owner(of: row) else { return }
        move(row, into: pinned ? space.pinnedContainerID : space.todayContainerID, pinned: pinned, at: pinned ? nil : 0)
    }

    public func setFavorite(_ id: UUID, _ favorite: Bool) {
        let row = items[id]?.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil } ?? id
        guard let space = owner(of: row) else { return }
        move(row, into: favorite ? space.favoritesContainerID : space.todayContainerID, pinned: favorite, at: favorite ? nil : 0)
    }

    public func moveTab(_ id: UUID, toFolder target: UUID) {
        guard items[target]?.isFolder == true, owner(of: target)?.id == owner(of: id)?.id, items[id]?.isTab == true else { return }
        let row = items[id]?.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil } ?? id
        move(row, into: target, pinned: isPinned(target), at: nil)
    }

    /// Pair tabs in one space and retain the first tab's original place in the sidebar.
    @discardableResult
    public func splitTabs(_ first: UUID, _ second: UUID, orientation: SplitOrientation = .horizontal) -> SidebarItem? {
        guard first != second, let a = items[first], a.isTab, let b = items[second], b.isTab,
              let parent = a.parentID, let secondParent = b.parentID, items[secondParent]?.isSplit != true,
              items[parent]?.isSplit != true, owner(of: first)?.id == owner(of: second)?.id,
              var index = items[parent]?.children.firstIndex(of: first) else { return nil }
        if secondParent == parent, let secondIndex = items[parent]?.children.firstIndex(of: second), secondIndex < index { index -= 1 }
        var split = SidebarItem.split(parent: parent)
        var properties = SplitData()
        properties.orientation = orientation
        properties.focusTabID = first
        split.data = .split(properties)
        detach(first)
        detach(second)
        insert(split, into: parent, at: index)
        insert(a, into: split.id, at: nil)
        insert(b, into: split.id, at: nil)
        selectTab(first)
        return items[split.id]
    }

    public func separateSplit(_ id: UUID) {
        let splitID = items[id]?.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil } ?? id
        guard let split = items[splitID], split.isSplit, let parent = split.parentID,
              let slot = items[parent]?.children.firstIndex(of: splitID) else { return }
        detach(splitID)
        for (offset, child) in children(of: splitID).enumerated() { insert(child, into: parent, at: slot + offset) }
        items[splitID] = nil
    }

    public func recordNavigation(_ id: UUID, url: String?, title: String?) {
        guard var item = items[id], var tab = item.tab else { return }
        let pinned = isPinned(id)
        tab.noteNavigation(to: url, pinned: pinned)
        if let title { tab.noteTitle(title, pinned: pinned) }
        item.data = .tab(tab)
        items[id] = item
    }

    @discardableResult
    public func resetPinned(_ id: UUID) -> String? {
        guard var item = items[id], var tab = item.tab, isPinned(id) else { return nil }
        tab.returnHome()
        item.data = .tab(tab)
        items[id] = item
        return tab.url
    }

    public func closeTab(_ id: UUID) {
        if isPinned(id) {
            guard let home = owner(of: id) else { return }
            closedPinned.removeAll { $0.id == id }
            closedPinned.insert((id, Date()), at: 0)
            if closedPinned.count > ArchiveLimit.kept { closedPinned.removeLast() }
            _ = resetPinned(id)
            if selection[home.id] == id {
                let next = CloseSuccessor.afterPinned(closing: id, isSplit: items[id]?.parentID.flatMap { items[$0]?.isSplit } == true,
                    previous: previous.flatMap { belongs($0, to: home.id) ? $0 : nil }, hasPage: openPage)
                selection[home.id] = next
            }
            return
        }
        removeTab(id)
    }

    public func removeTab(_ id: UUID) { archiveTab(id, reason: .manual) }

    public func appendImportedArchive(_ entry: ArchivedItem) {
        guard !archive.contains(where: { $0.archivedAt == entry.archivedAt && $0.item.tab?.url == entry.item.tab?.url }) else { return }
        archive.append(entry)
        archive.sort { $0.archivedAt > $1.archivedAt }
        let overflow = ArchiveLimit.overflow(archive.count)
        if overflow > 0 { archive.removeLast(overflow) }
    }

    /// Returns every tab removed from Today, including empty tabs with no archive entry.
    @discardableResult
    public func autoArchive(now: Date = Date(), preserving: Set<UUID> = [],
                            choiceForProfile: (UUID?) -> AutoArchiveChoice = { _ in AutoArchive.defaultChoice }) -> [UUID] {
        archiveIdleTabs(now: now, preserving: preserving) { choiceForProfile($0).interval }
    }

    @discardableResult
    public func autoArchive(after seconds: TimeInterval, now: Date = Date()) -> [UUID] {
        archiveIdleTabs(now: now, preserving: []) { _ in seconds }
    }

    private func archiveIdleTabs(now: Date, preserving: Set<UUID>, delay: (UUID?) -> TimeInterval?) -> [UUID] {
        let selected = Set(selection.values).union(preserving)
        var removed: [UUID] = []
        for space in orderedSpaces {
            guard let delay = delay(space.profileID), delay > 0 else { continue }
            let today = tabItems(below: space.todayContainerID).map(AutoArchive.Tab.init)
            let due = AutoArchive.due(today, selected: selected, after: delay, now: now)
            for id in due {
                archiveTab(id, reason: .auto, now: now)
                if items[id] == nil { removed.append(id) }
            }
        }
        return removed
    }

    @discardableResult
    public func restoreLast() -> SidebarItem? {
        if let pinned = closedPinned.first, let item = items[pinned.id], pinned.date >= (archive.first?.archivedAt ?? .distantPast) {
            selectTab(item.id)
            return item
        }
        guard let last = archive.first else { return nil }
        return restoreArchived(last.id)
    }

    @discardableResult
    public func restoreArchived(_ id: UUID) -> SidebarItem? {
        guard items[id] == nil, let at = archive.firstIndex(where: { $0.id == id }) else { return nil }
        let entry = archive.remove(at: at)
        var item = entry.item
        let space = entry.sourceSpaceID.flatMap { id in base.spaces.first { $0.id == id } } ?? activeSpace
        let folder = entry.sourceFolderID.flatMap { items[$0]?.isFolder == true && belongs($0, to: space.id) ? $0 : nil }
        let parent = folder ?? (entry.wasPinned ? space.pinnedContainerID : space.todayContainerID)
        let index = SidebarEdits.restoreIndex(entry, insideFolder: folder != nil, inPlace: true, spaceID: space.id,
                                              childCount: items[parent]?.children.count ?? 0)
        item.children = []
        item.isUnread = false
        insert(item, into: parent, at: index)
        selectTab(item.id)
        return items[item.id]
    }

    private func archiveTab(_ id: UUID, reason: ArchiveReason, now: Date = Date()) {
        guard let item = items[id], item.isTab, let space = owner(of: id) else { return }
        let pinned = isPinned(id)
        let folder = item.parentID.flatMap { items[$0]?.isFolder == true ? $0 : nil }
        let parent = item.parentID.flatMap { items[$0] }
        let index = SidebarEdits.archiveIndex(id, parent: parent, space: space, pinned: pinned)
        let sibling = parent.flatMap { split in split.isSplit ? split.children.first { $0 != id && items[$0]?.isTab == true } : nil }
        let replacement = sibling ?? CloseSuccessor.next(closing: id, previous: previous.flatMap { belongs($0, to: space.id) ? $0 : nil },
            hasPage: openPage, list: pinned ? [] : tabItems(below: space.todayContainerID).map(\.id))
        detach(id)
        items[id] = nil
        if let parent, parent.isSplit { collapseSplit(parent.id) }
        if !item.isEmptyTab {
            archive.insert(ArchivedItem(archivedAt: now, reason: reason, sourceSpaceID: space.id, wasPinned: pinned, item: item,
                                        sourceFolderID: folder, sourceIndex: index), at: 0)
            let overflow = ArchiveLimit.overflow(archive.count)
            if overflow > 0 { archive.removeLast(overflow) }
        }
        for space in selection.keys.filter({ selection[$0] == id }) { selection[space] = replacement }
        closedPinned.removeAll { $0.id == id }
    }

    private func insert(_ item: SidebarItem, into parentID: UUID, at index: Int?) {
        guard var parent = items[parentID] else { return }
        var item = item
        item.parentID = parentID
        parent.children.insert(item.id, at: min(max(index ?? parent.children.count, 0), parent.children.count))
        items[parentID] = parent
        items[item.id] = item
    }

    private func detach(_ id: UUID) {
        guard let parent = items[id]?.parentID else { return }
        items[parent]?.children.removeAll { $0 == id }
    }

    private func move(_ id: UUID, into parent: UUID, pinned: Bool, at index: Int?) {
        guard var item = items[id], item.parentID != parent, items[parent] != nil else { return }
        detach(id)
        if pinned, var tab = item.tab { tab.makeCurrentPageHome(); item.data = .tab(tab) }
        insert(item, into: parent, at: index)
    }

    private func collapseSplit(_ id: UUID) {
        guard let split = items[id], split.children.count <= 1, let parent = split.parentID,
              let index = items[parent]?.children.firstIndex(of: id) else { return }
        detach(id)
        items[id] = nil
        if let first = split.children.first.flatMap({ items[$0] }) { insert(first, into: parent, at: index) }
    }

    private func tabItems(below id: UUID) -> [SidebarItem] {
        var seen: Set<UUID> = [id]
        func walk(_ id: UUID, depth: Int) -> [SidebarItem] {
            guard depth < 128 else { return [] }
            return children(of: id).flatMap { child -> [SidebarItem] in
                guard seen.insert(child.id).inserted else { return [] }
                return child.isTab ? [child] : walk(child.id, depth: depth + 1)
            }
        }
        return walk(id, depth: 0)
    }

    private func root(of id: UUID) -> SidebarItem? {
        var next: UUID? = id
        var seen: Set<UUID> = []
        while let id = next, seen.insert(id).inserted, let item = items[id] {
            if item.container != nil { return item }
            next = item.parentID
        }
        return nil
    }

    private func owner(of id: UUID) -> Space? {
        if belongs(id, to: focus) { return activeSpace }
        guard let sid = root(of: id)?.container?.spaceID else { return nil }
        return base.spaces.first { $0.id == sid }
    }

    private func belongs(_ id: UUID, to space: UUID) -> Bool {
        guard let root = root(of: id), let target = base.spaces.first(where: { $0.id == space }) else { return false }
        return [target.favoritesContainerID, target.pinnedContainerID, target.todayContainerID].contains(root.id)
    }

    private func openPage(_ id: UUID) -> Bool {
        guard items[id]?.isTab == true, !closedPinned.contains(where: { $0.id == id }) else { return false }
        return hasPage?(id) ?? shown.newestFirst.contains(id)
    }
}
