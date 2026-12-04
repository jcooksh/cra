import Foundation

/// Arc's saved sidebar as a tree. The platform importers attach their own profile and favicon data.
public enum ArcSidebarReader {
    public struct Split {
        public var vertical = false
        public var widthFactors: [Double?]
        public var focusIndex: Int?
    }

    public struct Item {
        public let id: String
        public let customTitle: String?
        public let pageTitle: String
        public var url: String? = nil
        public let createdAt: Date
        public var children: [Item] = []
        public var split: Split? = nil
        public var liveFolder: Any? = nil
        public var liveItemURL: String? = nil
    }

    public struct Space {
        public let id: String
        public let title: String
        public let metadata: [String: Any]
        public let favorites: [FavoriteList]
        public let pinned: [Item]
        public let today: [Item]
        public let skipped: [ImportSkip]
    }

    public struct FavoriteList {
        public let id: String
        public let items: [Item]
        public let skipped: [ImportSkip]
    }

    public struct ArchivedItem {
        public let id: String?
        public let customTitle: String?
        public let pageTitle: String
        public let url: String
        public let archivedAt: Date
        public let auto: Bool
        public let spaceID: String?
    }

    public struct Archive {
        public let items: [ArchivedItem]
        public let skipped: [ImportSkip]
    }

    public enum ReadError: Error { case unreadableSidebar }

    public static func spaces(from data: Data) throws -> [Space]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any],
              let containers = sidebar["containers"] as? [[String: Any]] else { throw ReadError.unreadableSidebar }
        // A stale spaces container can precede the active one. Prefer the largest one.
        guard let main = containers.filter({ $0["spaces"] != nil })
            .max(by: { pairs($0["items"]).count < pairs($1["items"]).count }) else { return nil }
        let orderedItems = pairs(main["items"])
        // On duplicate IDs, Arc uses the last entry.
        let items = Dictionary(orderedItems, uniquingKeysWith: { _, later in later })
        var favoriteIDs: Set<String> = []
        var favorites: [(profile: NSDictionary?, list: FavoriteList)] = []
        for (id, _) in orderedItems where favoriteIDs.insert(id).inserted {
            guard let data = items[id]?["data"] as? [String: Any],
                  let container = data["itemContainer"] as? [String: Any],
                  let type = container["containerType"] as? [String: Any],
                  let top = type["topApps"] as? [String: Any] else { continue }
            let tree = children(of: id, in: items)
            let skipped = tree.skipped.map { skip in
                var entry = skip
                entry.kind = .favorites
                entry.favoritesList = id
                return entry
            }
            favorites.append((top["_0"] as? NSDictionary, FavoriteList(id: id, items: tree.items, skipped: skipped)))
        }

        return pairs(main["spaces"]).map { id, space in
            let containers = idPairs(space["containerIDs"])
            let pinned = children(of: containers["pinned"], in: items)
            let today = children(of: containers["unpinned"], in: items)
            let own = favorites.first { $0.profile?.isEqual(space["profile"] as? NSDictionary) == true }
            let visibleFavorites = own.map { [$0.list] } ?? favorites.map(\.list)
            let skipped = visibleFavorites.sorted { $0.id < $1.id }.flatMap(\.skipped) + pinned.skipped + today.skipped
            return Space(id: id, title: space["title"] as? String ?? "Space", metadata: space,
                         favorites: visibleFavorites, pinned: pinned.items, today: today.items, skipped: skipped)
        }
    }

    public static func archive(from data: Data?) -> Archive {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["items"] as? [Any] else { return Archive(items: [], skipped: []) }
        var items: [ArchivedItem] = [], skipped: [ImportSkip] = []
        for case let entry as [String: Any] in entries {
            guard let item = entry["sidebarItem"] as? [String: Any], let data = item["data"] as? [String: Any],
                  let tab = data["tab"] as? [String: Any] else { continue }
            let customTitle = item["title"] as? String
            let pageTitle = tab["savedTitle"] as? String ?? ""
            guard let url = tab["savedURL"] as? String, ImportedAddress.keeps(url) else {
                ImportSkip.leftOut(tab["savedURL"] as? String, title: customTitle ?? pageTitle, kind: .archive).map { skipped.append($0) }
                continue
            }
            items.append(ArchivedItem(id: item["id"] as? String, customTitle: customTitle, pageTitle: pageTitle,
                                      url: url, archivedAt: refDate(entry["archivedAt"]), auto: (entry["reason"] as? String) == "auto",
                                      spaceID: tagged(entry["source"], "space")))
        }
        items.sort { $0.archivedAt > $1.archivedAt }
        let limit = 1500
        if items.count > limit {
            skipped += items[limit...].map {
                ImportSkip(title: $0.customTitle ?? $0.pageTitle, url: $0.url, reason: .olderArchive(limit: limit), kind: .archive)
            }
            items.removeLast(items.count - limit)
        }
        return Archive(items: items, skipped: skipped)
    }

    private static func children(of container: String?, in items: [String: [String: Any]]) -> (items: [Item], skipped: [ImportSkip]) {
        guard let container, let ids = items[container]?["childrenIds"] as? [String] else { return ([], []) }
        var visited: Set<String> = [container]
        var skipped: [ImportSkip] = []

        func convert(_ id: String, level: Int) -> Item? {
            // A damaged file can contain cycles or exceed the recursion stack.
            guard level < 256, visited.insert(id).inserted, let item = items[id],
                  let data = item["data"] as? [String: Any] else { return nil }
            let title = item["title"] as? String
            let createdAt = refDate(item["createdAt"])
            if let tab = data["tab"] as? [String: Any] {
                let pageTitle = tab["savedTitle"] as? String ?? ""
                guard let url = tab["savedURL"] as? String, ImportedAddress.keeps(url) else {
                    ImportSkip.leftOut(tab["savedURL"] as? String, title: title ?? pageTitle).map { skipped.append($0) }
                    return nil
                }
                return Item(id: id, customTitle: title, pageTitle: pageTitle, url: url, createdAt: createdAt,
                            liveItemURL: tagged(tab["liveItemID"], "url"))
            }
            let children = item["childrenIds"] as? [String] ?? []
            if let list = data["list"] as? [String: Any] {
                return Item(id: id, customTitle: title, pageTitle: title ?? "Folder", createdAt: createdAt,
                            children: children.compactMap { convert($0, level: level + 1) }, liveFolder: list["automaticLiveFolderData"])
            }
            guard data["splitView"] != nil || data["tabGroup"] != nil else { return nil }
            let panes = children.compactMap { cid in convert(cid, level: level + 1).map { (id: cid, item: $0) } }
            guard panes.count > 1 else { return panes.first?.item }
            var split = Split(widthFactors: Array(repeating: nil, count: panes.count))
            if let layout = data["splitView"] as? [String: Any] {
                split.vertical = (layout["layoutOrientation"] as? String) == "vertical"
                for (pid, value) in entries(layout["itemWidthFactors"]) {
                    if let factor = (value as? NSNumber)?.doubleValue,
                       let index = panes.firstIndex(where: { $0.id == pid }) { split.widthFactors[index] = factor }
                }
                split.focusIndex = (layout["focusItemID"] as? String).flatMap { f in panes.firstIndex { $0.id == f } }
            }
            return Item(id: id, customTitle: title, pageTitle: "Split View", createdAt: createdAt, children: panes.map(\.item), split: split)
        }

        let converted = ids.compactMap { convert($0, level: 0) }
        return (converted, skipped)
    }

    private static func refDate(_ value: Any?) -> Date {
        (value as? Double).map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date()
    }

    /// Arc writes ordered dictionaries as alternating keys and values.
    private static func entries(_ list: Any?) -> [(String, Any)] {
        guard let array = list as? [Any] else { return [] }
        return stride(from: 0, to: max(0, array.count - 1), by: 2).compactMap { index in
            (array[index] as? String).map { ($0, array[index + 1]) }
        }
    }

    private static func pairs(_ list: Any?) -> [(String, [String: Any])] {
        // Some damaged files have stray entries between records. Resume at the next valid pair.
        guard let array = list as? [Any] else { return [] }
        var values: [(String, [String: Any])] = []
        var index = 0
        while index + 1 < array.count {
            if let id = array[index] as? String, let value = array[index + 1] as? [String: Any] {
                values.append((id, value))
                index += 1
            }
            index += 1
        }
        return values
    }

    private static func idPairs(_ list: Any?) -> [String: String] {
        Dictionary(entries(list).compactMap { key, value in (value as? String).map { (key, $0) } },
                   uniquingKeysWith: { _, later in later })
    }

    private static func tagged<T>(_ value: Any?, _ key: String) -> T? {
        ((value as? [String: Any])?[key] as? [String: Any])?["_0"] as? T
    }
}
