import CraCore
import Foundation

enum SuggestionKind: Equatable {
    case switchToTab(UUID)
    case archived(UUID)
    case history
    case navigate
    case search
    case topDomain
    case command(String)
    case switchSpace(UUID)
    case moveToSpace(UUID)
    case revealFolder(UUID)
    case moveToFolder(UUID)
}

struct Suggestion: Identifiable, Equatable {
    let id: String
    let kind: SuggestionKind
    let title: String
    var subtitle: String
    let url: String?
    var faviconKey: String?
    let symbol: String?
    let trailing: String?
    var score: Double
    var spaceID: UUID? = nil
    /// Matched only as scattered letters ("pota" in "grænselandsPOrTAl"): listed after the
    /// search engine's suggestions, which Arc shows instead of such matches.
    var loose = false
    /// A search engine's suggestion that is an address (a `.history` row the user may never have visited).
    var fromSearchEngine = false
    /// A space's row: the space's name, drawn in a pill after "Focus on" with its emoji (`trailing`), as Arc does.
    var pillName: String? = nil
    /// A site the user may never have been to, whose icon is not asked for (SiteIconQueue): anything but
    /// one of the user's tabs, archived tabs or visited pages.
    var isPresetSite: Bool {
        switch kind {
        case .switchToTab, .archived: return false
        case .history: return fromSearchEngine
        default: return true
        }
    }
    var tabID: UUID? {
        if case .switchToTab(let id) = kind { return id }
        return nil
    }


    nonisolated static func humanURL(_ url: String) -> String {
        // Chromium's pages read cra://, as Arc's read arc:// (#944).
        var s = ChromePageAddress.display(url)
        for p in ["https://www.", "http://www.", "https://", "http://"] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)); break }
        if s.hasSuffix("/") { s.removeLast() }
        if s.count > 70 { s = String(s.prefix(67)) + "…" }
        return s
    }
}
