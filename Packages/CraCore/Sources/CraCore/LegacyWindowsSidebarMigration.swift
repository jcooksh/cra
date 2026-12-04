import Foundation

/// Converts the Windows preview's JSON workspace into Cra's shared sidebar model.
struct LegacyWindowsSidebarMigration {
    let document: SidebarDocument
    let archive: [ArchivedItem]
    let focusedSpace: UUID?
    let selectedTabs: [UUID: UUID]

    private static let filename = "windows-sidebar.json"
    private static let maximumBytes = 32 * 1024 * 1024

    private enum MigrationError: LocalizedError {
        case invalidWorkspace, workspaceTooLarge

        var errorDescription: String? {
            switch self {
            case .invalidWorkspace: return "Cra could not read the Windows preview workspace. The original file is still available."
            case .workspaceTooLarge: return "The Windows preview workspace is too large to migrate. The original file is still available."
            }
        }
    }

    private enum Group: Int {
        case today, pinned, favorite

        func container(in space: Space) -> UUID {
            switch self {
            case .today: return space.todayContainerID
            case .pinned: return space.pinnedContainerID
            case .favorite: return space.favoritesContainerID
            }
        }
    }

    private struct Preview: Decodable {
        var spaces: [PreviewSpace]
        var profiles: [PreviewProfile]?
        var archive: [PreviewArchive]?
        var currentSpace: UUID?
    }

    private struct PreviewSpace: Decodable {
        var id: UUID
        var name: String
        var color: String?
        var profile: String?
        var selected: UUID?
        var tabs: [PreviewTab]
        var folders: [PreviewFolder]?
    }

    private struct PreviewProfile: Decodable {
        var key: String
        var name: String
    }

    private struct PreviewFolder: Decodable {
        var id: UUID
        var name: String
        var parentId: UUID?
        var group: Int?

        var section: Group { group.flatMap(Group.init(rawValue:)) ?? .pinned }
    }

    private struct PreviewTab: Decodable {
        var id: UUID
        var url: String
        var home: String?
        var title: String?
        var name: String?
        var group: Int?
        var folder: UUID?
        var splitWith: UUID?
        var lastActive: String?

        var section: Group { group.flatMap(Group.init(rawValue:)) ?? .today }
    }

    private struct PreviewArchive: Decodable {
        var tab: PreviewTab
        var space: UUID
        var closed: String
    }

    static func read(from directory: URL) throws -> Self? {
        let source = directory.appendingPathComponent(filename)
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path) else { return nil }
        let attributes = try manager.attributesOfItem(atPath: source.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw MigrationError.invalidWorkspace }
        if let count = attributes[.size] as? NSNumber, count.int64Value > maximumBytes { throw MigrationError.workspaceTooLarge }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            guard data.count + chunk.count <= maximumBytes else { throw MigrationError.workspaceTooLarge }
            data.append(chunk)
        }
        guard let preview = try? JSONDecoder().decode(Preview.self, from: data), !preview.spaces.isEmpty else {
            throw MigrationError.invalidWorkspace
        }
        return try convert(preview)
    }

    private static func convert(_ preview: Preview) throws -> Self {
        let archive = preview.archive ?? []
        let counts = preview.spaces.reduce(0) { $0 + $1.tabs.count + ($1.folders?.count ?? 0) }
        guard preview.spaces.count <= 2_000, (preview.profiles?.count ?? 0) <= 2_000,
              counts <= 100_000, archive.count <= 100_000 else { throw MigrationError.workspaceTooLarge }

        let now = Date()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let whole = ISO8601DateFormatter()
        func date(_ value: String?) -> Date? {
            guard let value, value.utf8.count <= 40 else { return nil }
            return fractional.date(from: value) ?? whole.date(from: value)
        }

        var profileIDs: [String: UUID] = [:]
        var profiles: [BrowserProfile] = []
        func profileID(_ key: String?, name: String? = nil) -> UUID? {
            guard let key, !key.isEmpty, key != "Default", key.utf8.count <= 4_096 else { return nil }
            if let id = profileIDs[key] { return id }
            var id = legacyProfileID(key) ?? UUID()
            if profileIDs.values.contains(id) { id = UUID() }
            profileIDs[key] = id
            profiles.append(BrowserProfile(id: id, name: label(name ?? key, fallback: "Profile")))
            return id
        }
        for profile in preview.profiles ?? [] { _ = profileID(profile.key, name: profile.name) }
        let defaultProfile = preview.profiles?.first(where: { $0.key == "Default" }).map { label($0.name, fallback: "Default") }

        var spaces: [Space] = []
        var rows: [UUID: SidebarItem] = [:]
        var folderOwners: [UUID: (space: UUID, group: Group)] = [:]
        var selected: [UUID: UUID] = [:]
        var seenSpaces = Set<UUID>()
        for source in preview.spaces {
            guard seenSpaces.insert(source.id).inserted else { throw MigrationError.invalidWorkspace }
            let built = SidebarEdits.newSpace(title: label(source.name, fallback: "Space"), emoji: "", theme: theme(source.color), now: now, id: source.id)
            var space = built.space
            space.profileID = profileID(source.profile)
            spaces.append(space)
            for container in built.containers { rows[container.id] = container }

            let folders = source.folders ?? []
            var byFolder: [UUID: PreviewFolder] = [:]
            for folder in folders {
                guard byFolder.updateValue(folder, forKey: folder.id) == nil, rows[folder.id] == nil else {
                    throw MigrationError.invalidWorkspace
                }
            }
            for folder in folders {
                let parent = validParent(of: folder, folders: byFolder) ?? folder.section.container(in: space)
                rows[folder.id] = SidebarItem(id: folder.id, parentID: parent, title: label(folder.name, fallback: "Folder"),
                                              children: [], isUnread: false, createdAt: now, data: .folder)
                folderOwners[folder.id] = (space.id, folder.section)
            }
            for folder in folders {
                if let parent = rows[folder.id]?.parentID { rows[parent]?.children.append(folder.id) }
            }

            var byTab: [UUID: PreviewTab] = [:]
            for tab in source.tabs {
                guard byTab.updateValue(tab, forKey: tab.id) == nil, rows[tab.id] == nil else {
                    throw MigrationError.invalidWorkspace
                }
                let parent = tab.folder.flatMap { byFolder[$0]?.section == tab.section ? $0 : nil } ?? tab.section.container(in: space)
                rows[tab.id] = makeTab(tab, parent: parent, lastActive: date(tab.lastActive), now: now)
            }
            var paired = Set<UUID>()
            for tab in source.tabs where !paired.contains(tab.id) {
                guard let parent = rows[tab.id]?.parentID else { continue }
                // A preview split linked two tabs. A canonical split can retain both positions only
                // when the panes belonged to the same parent.
                if let partner = tab.splitWith, partner != tab.id, byTab[partner]?.splitWith == tab.id,
                   rows[partner]?.parentID == parent {
                    var split = SidebarItem.split(parent: parent)
                    var details = SplitData()
                    details.focusTabID = source.selected == partner ? partner : tab.id
                    split.children = [tab.id, partner]
                    split.data = .split(details)
                    rows[split.id] = split
                    rows[tab.id]?.parentID = split.id
                    rows[partner]?.parentID = split.id
                    rows[parent]?.children.append(split.id)
                    paired.insert(partner)
                } else {
                    rows[parent]?.children.append(tab.id)
                }
            }
            if let tab = source.selected, byTab[tab] != nil { selected[space.id] = tab }
        }

        var archivedTabs = Set<UUID>()
        // The preview wrote archive entries newest first. Preserve that order for equal timestamps.
        let dated: [(index: Int, record: PreviewArchive, closed: Date)] = archive.enumerated().map { index, entry in
            (index, entry, date(entry.closed) ?? now)
        }
        let ordered = dated.sorted { first, second in
            if first.closed == second.closed { return first.index < second.index }
            return first.closed > second.closed
        }
        var convertedArchive: [ArchivedItem] = []
        for entry in ordered where convertedArchive.count < ArchiveLimit.kept {
            let record = entry.record
            guard rows[record.tab.id] == nil, archivedTabs.insert(record.tab.id).inserted else { continue }
            let folder = record.tab.folder.flatMap { id -> UUID? in
                guard let owner = folderOwners[id], owner.space == record.space, owner.group == record.tab.section else { return nil }
                return id
            }
            let row = makeTab(record.tab, parent: folder, lastActive: date(record.tab.lastActive), now: entry.closed)
            convertedArchive.append(ArchivedItem(archivedAt: entry.closed, reason: .manual, sourceSpaceID: record.space,
                wasPinned: record.tab.section != .today, item: row, sourceFolderID: folder))
        }
        let document = SidebarDocument(spaceOrder: spaces.map(\.id), spaces: spaces, items: Array(rows.values),
            profiles: profiles.isEmpty ? nil : profiles, defaultProfileName: defaultProfile == "Default" ? nil : defaultProfile)
        return Self(document: document, archive: convertedArchive, focusedSpace: preview.currentSpace, selectedTabs: selected)
    }

    private static func validParent(of folder: PreviewFolder, folders: [UUID: PreviewFolder]) -> UUID? {
        guard let parent = folder.parentId, folders[parent]?.section == folder.section else { return nil }
        var visited: Set<UUID> = [folder.id]
        var cursor: UUID? = parent
        while let id = cursor, let next = folders[id], next.section == folder.section {
            // Malformed cycles and pathological depth cannot become recursive sidebar rows.
            guard visited.count < 96, visited.insert(id).inserted else { return nil }
            cursor = next.parentId
        }
        return parent
    }

    private static func makeTab(_ source: PreviewTab, parent: UUID?, lastActive: Date?, now: Date) -> SidebarItem {
        let url = restorableURL(source.url) ?? "about:blank"
        var data = TabData(url: url, title: source.title.map { label($0, fallback: "") } ?? "")
        data.savedURL = source.home.flatMap(restorableURL) ?? url
        data.timeLastActiveAt = lastActive
        data.noteTitle(data.savedTitle, pinned: source.section != .today)
        return SidebarItem(id: source.id, parentID: parent, title: source.name.map { label($0, fallback: "") },
                           children: [], isUnread: false, createdAt: lastActive ?? now, data: .tab(data))
    }

    private static func restorableURL(_ value: String) -> String? {
        guard value.utf8.count <= 32_768, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        if value == "about:blank" { return value }
        guard let parts = URLComponents(string: value), parts.user == nil, parts.password == nil else { return nil }
        switch parts.scheme?.lowercased() {
        case "http", "https": return parts.host?.isEmpty == false ? parts.string : nil
        case "file":
            guard value.lowercased().hasPrefix("file:///"), parts.host?.isEmpty != false, !parts.path.hasPrefix("//") else { return nil }
            return parts.string
        default: return nil
        }
    }

    private static func label(_ value: String, fallback: String) -> String {
        let value = String(value.prefix(4_096)).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? fallback : value
    }

    private static func theme(_ color: String?) -> SpaceTheme {
        guard let color, color.utf8.count == 7, color.first == "#", color.dropFirst().allSatisfy(\.isHexDigit) else {
            return SpaceTheme.presets[0]
        }
        return SpaceTheme(colors: [color], intensity: 1, noise: 0, appearance: "dark", accent: color, solid: true)
    }

    private static func legacyProfileID(_ key: String) -> UUID? {
        guard key.hasPrefix("Cra-") else { return nil }
        let digits = Array(key.dropFirst(4))
        guard digits.count == 32 else { return nil }
        return UUID(uuidString: [String(digits[0..<8]), String(digits[8..<12]), String(digits[12..<16]),
                                 String(digits[16..<20]), String(digits[20..<32])].joined(separator: "-"))
    }
}
