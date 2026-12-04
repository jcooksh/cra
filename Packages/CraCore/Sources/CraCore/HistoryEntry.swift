import Foundation

public struct HistoryEntry: Codable, Equatable {
    public var url: String
    public var title: String
    public var lastVisit: Date
    public var visitCount: Int
    /// The profiles the page was visited in (CommandBarProfileScope.key), so the command bar of a
    /// space on one profile doesn't suggest what was browsed on another (#609). nil for an entry
    /// saved before Cra kept them: its profile isn't known, and it is suggested everywhere as before.
    public var profiles: [String]? = nil
    /// How often the address was entered in the command bar (typed, or an Open URL or visited-page row
    /// picked; not a search), as Chromium's typed_count: ⌘T completes a site's name to the address typed
    /// most on it (TypedCompletion, #667). nil for never, so older files load and save as they were.
    public var typedCount: Int? = nil

    public init(url: String, title: String, lastVisit: Date, visitCount: Int) {
        self.url = url
        self.title = title
        self.lastVisit = lastVisit
        self.visitCount = visitCount
    }

    /// The in-memory index for Cra's on-disk array of history entries.
    public static func index(_ entries: [Self]) -> [String: Self] {
        Dictionary(entries.map { ($0.url, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// A loaded page contributes a visit to the tab's profile. The caller owns private-window policy and persistence.
    @discardableResult
    public static func recordVisit(url: String, title: String, profile: UUID?, in history: inout [String: Self], now: Date = Date()) -> Bool {
        guard url.hasPrefix("http") else { return false }
        var entry = history[url] ?? Self(url: url, title: title, lastVisit: now, visitCount: 0)
        entry.visited(in: profile)
        entry.visitCount += 1
        entry.lastVisit = now
        if !title.isEmpty { entry.title = title }
        history[url] = entry
        trim(&history)
        return true
    }

    /// Keep the 5,000 pages visited last.
    public static func trim(_ history: inout [String: Self]) {
        let overflow = history.count - 5_000
        guard overflow > 0 else { return }
        let oldest = history.values.sorted { $0.lastVisit < $1.lastVisit }.prefix(overflow)
        for entry in oldest { history[entry.url] = nil }
    }
}
