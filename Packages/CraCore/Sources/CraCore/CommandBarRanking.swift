import Foundation

/// The command bar's ranking pieces that need no store (SuggestionEngine, GitHub #617): how much a
/// recent visit lifts a row, which switches count, the empty bar's most recent tabs, and the space the
/// typed text names. At 5,000 tabs a keystroke built a Date() twice per matching tab and the empty bar
/// sorted every tab to take seven.
public enum CommandBarRanking {
    /// Switches to a tab this recent count towards its rank.
    public static let switchWindow: TimeInterval = 7 * 86400
    /// Below this a text score means only scattered letters matched.
    public static let looseBelow = 50.0

    public static func tabMatch(_ query: CommandBarScore.Query, key: CommandBarScore.Key, customTitle: String?,
                                lastActive: Date?, recentSwitches: [Date]? = nil, now: Date) -> (score: Double, loose: Bool)? {
        let text = CommandBarScore.score(query, key)
        let named = customTitle?.lowercased().hasPrefix(query.text) == true
        let score = text + (named ? 40 : 0)
        guard score >= 30 else { return nil }
        let freshness = recencyBoost(age: lastActive.map { now.timeIntervalSince($0) })
        let switches = Double(Self.recentSwitches(recentSwitches, now: now)) * 3
        return (score + freshness + switches, text < looseBelow && !named)
    }

    public static func archiveMatch(_ query: CommandBarScore.Query, key: CommandBarScore.Key,
                                    archivedAt: Date, now: Date) -> (score: Double, loose: Bool)? {
        let text = CommandBarScore.score(query, key)
        let score = text * 0.85
        guard score >= 30 else { return nil }
        return (score + recencyBoost(age: now.timeIntervalSince(archivedAt)) * 0.5, text < looseBelow)
    }

    public static func historyMatch(_ query: CommandBarScore.Query, key: CommandBarScore.Key,
                                    visits: Int, lastVisit: Date, now: Date) -> (score: Double, loose: Bool)? {
        let text = CommandBarScore.score(query, key)
        let base = text * 0.8
        guard base >= 30 else { return nil }
        let score = base + min(Double(visits), 20) * 1.5 + recencyBoost(age: now.timeIntervalSince(lastVisit)) * 0.6
        return (score, text < looseBelow)
    }

    public static func actionName(_ name: String, query: String, triggers: [String]) -> Double {
        let name = name.lowercased()
        if name.hasPrefix(query) { return 80 }
        if name.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 68 }
        if triggers.contains(where: { $0.hasPrefix(query) }) { return 70 }
        return name.contains(query) ? 50 : 0
    }

    /// A strong host prefix leads. An open tab on that host supplies the completion and switches to that tab.
    public static func inlineCompletion<T>(_ query: String, candidates: [T], address: (T) -> String?, score: (T) -> Double,
                                           isOpenTab: (T) -> Bool, isTopDomain: (T) -> Bool = { _ in false }) -> (text: String, index: Int)? {
        guard query.count >= 2, !query.contains(" "), !TypedURL.looksLikeURL(query) || !query.contains("/") else { return nil }
        func completion(_ candidate: T) -> String? {
            guard let url = address(candidate), score(candidate) >= 90 || isTopDomain(candidate),
                  let host = URL(string: url)?.host?.lowercased() else { return nil }
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if bare.hasPrefix(query) && bare != query { return bare }
            if host.hasPrefix(query) && host != query { return host }
            return nil
        }
        for (index, candidate) in candidates.enumerated() {
            guard let host = completion(candidate) else { continue }
            if let tab = candidates.firstIndex(where: { isOpenTab($0) && completion($0) == host }), let url = address(candidates[tab]) {
                let full = CommandBarDedupe.completionAddress(url)
                return (full.lowercased().hasPrefix(query) && full.count > query.count ? full : host, tab)
            }
            return (host, index)
        }
        return nil
    }

    /// What a visit `age` seconds ago adds to a row's score (nil: never visited).
    public static func recencyBoost(age: TimeInterval?) -> Double {
        guard let age else { return 0 }
        if age < 600 { return 30 }
        if age < 3600 { return 22 }
        if age < 86400 { return 14 }
        if age < switchWindow { return 7 }
        return 0
    }

    /// How many of `switches` fall in the last week before `now`, at most 10.
    public static func recentSwitches(_ switches: [Date]?, now: Date) -> Int {
        guard let switches else { return 0 }
        let since = now.addingTimeInterval(-switchWindow)
        return min(switches.lazy.filter { $0 > since }.count, 10)
    }

    /// The `count` items with the latest `date`, latest first, ties in their given order: what sorting all
    /// of them and taking the first `count` gave, in one pass with no full sort.
    public static func mostRecent<T>(_ items: some Sequence<T>, count: Int, date: (T) -> Date) -> [T] {
        guard count > 0 else { return [] }
        var top: [(item: T, date: Date)] = []
        top.reserveCapacity(count + 1)
        for item in items {
            let d = date(item)
            if top.count == count, let last = top.last, d.isAtOrBefore(last.date) { continue }
            // After the last one with a date at least as late: ties keep their order.
            let at = top.firstIndex { $0.date < d } ?? top.count
            top.insert((item, d), at: at)
            if top.count > count { top.removeLast() }
        }
        return top.map(\.item)
    }

    /// Which of the ranked `rows` goes above the typed search: the first whose space's name (`spaceTitle`, nil for a row
    /// that switches to no space) starts with the lowercased text `q`. Arc lists "Focus on FINANCE" first for "finan" and
    /// selects it, so Return goes to the space. The start of the whole name only: a word inside it would take Return
    /// from a search that shares a word with the space. Nil for a single letter or an address ("localhost").
    public static func leadingSpace<T>(_ q: String, in rows: some Sequence<T>, spaceTitle: (T) -> String?) -> Int? {
        guard q.count >= 2, !TypedURL.looksLikeURL(q) else { return nil }
        for (i, row) in rows.enumerated() where spaceTitle(row)?.lowercased().hasPrefix(q) == true { return i }
        return nil
    }
}
