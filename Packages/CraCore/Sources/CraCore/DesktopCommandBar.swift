import Foundation

/// A snapshot of the current workspace's local command bar data, prepared when the bar opens.
public struct DesktopCommandBar {
    public enum Action: Equatable {
        case navigate(String)
        case search(String)
        case selectTab(UUID)
        case restoreArchive(UUID)
        case selectSpace(UUID)
    }

    public struct Row: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let action: Action
    }

    public struct Result: Equatable {
        public let rows: [Row]
        public let inlineCompletion: String?
    }

    private struct Candidate {
        let row: Row
        let key: CommandBarScore.Key
        let address: String
        let dedupeKeys: [String]
        let date: Date?
        var customTitle: String? = nil
        var visitCount: Int? = nil

        init(row: Row, address: String, date: Date?, customTitle: String? = nil, visitCount: Int? = nil) {
            self.row = row
            self.address = address
            self.date = date
            self.customTitle = customTitle
            self.visitCount = visitCount
            key = CommandBarInput.key(title: row.title, address: address)
            dedupeKeys = CommandBarDedupe.keys(id: row.id, url: address, title: row.title)
        }
    }

    private struct Ranked {
        let row: Row
        let address: String?
        let dedupeKeys: [String]
        let score: Double
        var spaceTitle: String? = nil

        var isOpenTab: Bool {
            if case .selectTab = row.action { return true }
            return false
        }
    }

    private let tabs: [Candidate]
    private let archive: [Candidate]
    private let history: [Candidate]
    private let spaces: [Space]
    private let engine: SearchEngine

    public init(workspace: DesktopSidebar, engine: SearchEngine = .google, privateBrowsing: Bool = false,
                currentSpaceOnly: Bool = false, history: [HistoryEntry] = []) {
        let active = workspace.activeSpace
        let available = workspace.orderedSpaces
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let activeOnly = privateBrowsing || currentSpaceOnly
        let selected = workspace.selectedTab?.id
        var openTabs = Set<UUID>()
        var openAddresses = Set<String>()
        tabs = (activeOnly ? [active] : available).flatMap { space in
            workspace.tabs(in: space.id).compactMap { item -> Candidate? in
                guard let tab = item.tab else { return nil }
                openAddresses.insert(tab.url)
                guard item.id != selected, openTabs.insert(item.id).inserted else { return nil }
                let subtitle = [space.title, workspace.isPinned(item.id) ? "Pinned" : "", CommandBarInput.displayAddress(tab.url)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                let row = Row(id: "tab:\(item.id)", title: item.displayTitle, subtitle: subtitle, action: .selectTab(item.id))
                return Candidate(row: row, address: tab.url, date: tab.timeLastActiveAt, customTitle: item.title)
            }
        }
        archive = privateBrowsing ? [] : workspace.archive.compactMap { entry in
            guard let tab = entry.item.tab, CommandBarProfileScope.suggests(entry, spaceProfile: { byID[$0]?.profileID }, on: active.profileID) else {
                return nil
            }
            let subtitle = ["Archived", entry.sourceSpaceID.flatMap { byID[$0]?.title } ?? "", CommandBarInput.displayAddress(tab.url)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            let row = Row(id: "arch:\(entry.id)", title: entry.item.displayTitle, subtitle: subtitle, action: .restoreArchive(entry.id))
            return Candidate(row: row, address: tab.url, date: entry.archivedAt)
        }
        self.history = privateBrowsing ? [] : history.compactMap { entry in
            guard !openAddresses.contains(entry.url), CommandBarProfileScope.suggests(entry, on: active.profileID) else { return nil }
            let address = CommandBarInput.displayAddress(entry.url)
            let row = Row(id: "hist:\(entry.url)", title: entry.title.isEmpty ? address : entry.title, subtitle: address,
                          action: .navigate(entry.url))
            return Candidate(row: row, address: entry.url, date: entry.lastVisit, visitCount: entry.visitCount)
        }
        spaces = privateBrowsing ? [] : available.filter { $0.id != active.id }
        self.engine = active.searchEngine.flatMap(SearchEngine.init(rawValue:)) ?? engine
    }

    public func suggestions(for text: String, now: Date = Date()) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let query = CommandBarInput.query(trimmed)
        if query.isEmpty {
            let recent = CommandBarRanking.mostRecent(tabs, count: 7) { $0.date ?? .distantPast }
            let rows = recent.map(\.row) + archive.prefix(2).map(\.row)
            return Result(rows: Array(rows.prefix(CommandBarRowWindow.visibleRows)), inlineCompletion: nil)
        }

        let key = CommandBarScore.Query(query)
        var matched = tabs.compactMap { tab -> Ranked? in
            guard let match = CommandBarRanking.tabMatch(key, key: tab.key, customTitle: tab.customTitle, lastActive: tab.date, now: now) else { return nil }
            return Ranked(row: tab.row, address: tab.address, dedupeKeys: tab.dedupeKeys, score: match.score)
        }
        matched += archive.compactMap { entry -> Ranked? in
            guard let date = entry.date, let match = CommandBarRanking.archiveMatch(key, key: entry.key, archivedAt: date, now: now) else { return nil }
            return Ranked(row: entry.row, address: entry.address, dedupeKeys: entry.dedupeKeys, score: match.score)
        }
        matched += history.compactMap { entry -> Ranked? in
            guard let date = entry.date, let visits = entry.visitCount,
                  let match = CommandBarRanking.historyMatch(key, key: entry.key, visits: visits, lastVisit: date, now: now) else { return nil }
            return Ranked(row: entry.row, address: entry.address, dedupeKeys: entry.dedupeKeys, score: match.score)
        }
        if query.count >= 2 {
            matched += spaces.compactMap { space -> Ranked? in
                let title = CommandBarSpaceRow.title(space: space.title)
                let score = CommandBarRanking.actionName(title, query: query, triggers: [space.title.lowercased()])
                guard score > 0 else { return nil }
                let row = Row(id: "space:\(space.id)", title: title, subtitle: "Space", action: .selectSpace(space.id))
                return Ranked(row: row, address: nil, dedupeKeys: [row.id], score: score, spaceTitle: space.title)
            }
        }

        let deduped = CommandBarDedupe.kept(matched.map {
            .init(keys: $0.dedupeKeys, score: $0.score, isOpenTab: $0.isOpenTab)
        }).map { index, score in
            let item = matched[index]
            return Ranked(row: item.row, address: item.address, dedupeKeys: item.dedupeKeys, score: score, spaceTitle: item.spaceTitle)
        }
        let completion = CommandBarRanking.inlineCompletion(query, candidates: deduped, address: \.address, score: \.score, isOpenTab: \.isOpenTab)
        let lead = completion?.index ?? CommandBarRanking.leadingSpace(query, in: deduped, spaceTitle: \.spaceTitle)
        var rows = deduped.map(\.row)
        let typed = typedRow(trimmed)
        if let lead {
            let first = rows.remove(at: lead)
            rows.insert(first, at: 0)
            rows.insert(typed, at: 1)
        } else {
            rows.insert(typed, at: 0)
        }
        return Result(rows: Array(rows.prefix(CommandBarRowWindow.maxSuggestions)), inlineCompletion: completion?.text)
    }

    private func typedRow(_ input: String) -> Row {
        switch CommandBarInput.target(input, search: engine.searchURL) {
        case .navigate(let address): return Row(id: "typed", title: input, subtitle: "Open URL", action: .navigate(address))
        case .search(let address): return Row(id: "typed", title: input, subtitle: "Search \(engine.label)", action: .search(address))
        }
    }
}
