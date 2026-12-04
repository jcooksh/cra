import Foundation

/// The part of the shared Arc import plan the Windows sidebar can apply.
struct ArcImport: Encodable {
    struct Item: Encodable {
        let title: String
        let url: String?
        let children: [Item]
        let split: Bool

        init(_ item: ArcSidebarReader.Item) {
            title = item.customTitle ?? item.pageTitle
            url = item.url
            children = item.children.map(Self.init)
            split = item.split != nil
        }
    }

    struct Space: Encodable {
        let title: String
        let profile: String?
        let color: String?
        let favorites: [Item]
        let pinned: [Item]
        let today: [Item]

        init(_ space: ArcSidebarReader.Space) {
            title = space.title
            profile = ImportProfileMap.arcProfileFolder(space.metadata["profile"])
            color = ArcThemeImport.theme(from: space.metadata)?.resolved(systemDark: true).colors.first
            favorites = space.favorites.flatMap(\.items).map(Item.init)
            pinned = space.pinned.map(Item.init)
            today = space.today.map(Item.init)
        }
    }

    struct ArchivedTab: Encodable {
        let title: String
        let url: String
        let archivedAt: Date
        let spaceTitle: String?
    }

    enum ReadError: Error { case unreadable }

    let spaces: [Space]
    let archive: [ArchivedTab]

    init(sidebarBase64: String, archiveBase64: String?) throws {
        do {
            guard let sidebar = Data(base64Encoded: sidebarBase64), let source = try ArcSidebarReader.spaces(from: sidebar) else {
                throw ReadError.unreadable
            }
            spaces = source.map(Space.init)
            let titles = Dictionary(source.map { ($0.id, $0.title) }, uniquingKeysWith: { _, later in later })
            let archiveData = archiveBase64.flatMap { Data(base64Encoded: $0) }
            archive = ArcSidebarReader.archive(from: archiveData).items.map {
                ArchivedTab(title: $0.customTitle ?? $0.pageTitle, url: $0.url, archivedAt: $0.archivedAt,
                            spaceTitle: $0.spaceID.flatMap { titles[$0] })
            }
        } catch {
            throw ReadError.unreadable
        }
    }
}
