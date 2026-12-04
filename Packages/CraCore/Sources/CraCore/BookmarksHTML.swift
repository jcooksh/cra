import Foundation

/// A bookmark or folder in an imported outline, independent of platform UI and persistence.
public struct ImportOutlineItem: Codable, Equatable {
    public var title: String
    public var url: String?
    public var children: [ImportOutlineItem]
    public var createdAt: Date?

    public init(title: String, url: String? = nil, children: [ImportOutlineItem] = [], createdAt: Date? = nil) {
        self.title = title
        self.url = url
        self.children = children
        self.createdAt = createdAt
    }
}

public enum BookmarksHTML {
    /// Netscape bookmark file: `<DT><H3>` opens a folder whose items follow in
    /// a `<DL>`, `<DT><A HREF>` is a bookmark. Safari's Favorites folder becomes
    /// the pinned list; the Reading List is left out. `skip` hears of each bookmark left out.
    /// `barLeads`: the bookmarks bar's folder (PERSONAL_TOOLBAR_FOLDER, whatever the browser's
    /// language calls it) gives its items to the pinned list too, as a Chrome import does (#928).
    public static func read(html: String, barLeads: Bool = false,
                          skip: (ImportSkip) -> Void = { _ in }) -> (favorites: [ImportOutlineItem], folders: [ImportOutlineItem]) {
        let pattern = #"<DT\b[^>]*>\s*<H3\b([^>]*)>(.*?)</H3\s*>|(?:<DT\b[^>]*>\s*)?<A\b[^>]*?\bHREF\s*=\s*(["'])(.*?)\3[^>]*>(.*?)</A\s*>|</DL\s*>"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return ([], []) }
        // Stack of open folders; the bottom one is the file's root.
        var stack: [(name: String, items: [ImportOutlineItem], isBar: Bool)] = [("", [], false)]
        var barItems: [ImportOutlineItem] = []
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.range(at: 2).location != NSNotFound {
                let isBar = barLeads && stack.count == 1
                    && ns.substring(with: m.range(at: 1)).range(of: "PERSONAL_TOOLBAR_FOLDER=\"true\"", options: .caseInsensitive) != nil
                stack.append((unescape(ns.substring(with: m.range(at: 2))), [], isBar))
            } else if m.range(at: 4).location != NSNotFound {
                let url = unescape(ns.substring(with: m.range(at: 4)))
                let title = unescape(ns.substring(with: m.range(at: 5)))
                guard ImportedAddress.keeps(url) else {
                    // The Reading List stays out whole, so nothing in it is listed.
                    if stack.count < 2 || stack[1].name.lowercased() != "reading list" { ImportSkip.leftOut(url, title: title).map(skip) }
                    continue
                }
                stack[stack.count - 1].items.append(ImportOutlineItem(title: title, url: url))
            } else if stack.count > 1 {
                let done = stack.removeLast()
                if done.isBar { barItems += done.items }
                else if !done.items.isEmpty {
                    stack[stack.count - 1].items.append(ImportOutlineItem(title: done.name, children: done.items))
                }
            }
        }
        while stack.count > 1 {
            let done = stack.removeLast()
            if !done.items.isEmpty { stack[stack.count - 1].items.append(ImportOutlineItem(title: done.name, children: done.items)) }
        }
        var favorites: [ImportOutlineItem] = barItems, folders: [ImportOutlineItem] = []
        for item in stack[0].items {
            let name = item.title.lowercased()
            if (item.url == nil) && ["favorites", "favourites", "favorites bar", "favourites bar"].contains(name) { favorites += item.children }
            else if (item.url == nil) && name == "reading list" { continue }
            else if (item.url == nil) { folders.append(item) }
            else { favorites.append(item) }
        }
        return (favorites, folders)
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
