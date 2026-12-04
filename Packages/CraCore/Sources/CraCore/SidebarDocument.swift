import Foundation

// Cra's sidebar model. Shape follows what Arc persists in StorableSidebar.json
// (see docs/arc-reverse-engineering.md): spaces own a favorites, a pinned and a
// "today" container, tabs/folders are items in a tree keyed by id with explicit
// child ordering. Unlike Arc, favorites are not shared between spaces unless
// AppSettings.sharedFavorites is on (FavoritesSharing).

public typealias ItemID = UUID

public enum ContainerKind: Codable, Equatable, Hashable {
    case favorites(spaceID: UUID)
    case pinned(spaceID: UUID)
    case today(spaceID: UUID)

    public var spaceID: UUID {
        switch self {
        case .favorites(let id), .pinned(let id), .today(let id): return id
        }
    }

    /// Stands in for the space of a favorites container no one space owns: a profile's
    /// shared list (#154, `SidebarDocument.profileFavorites`), or the one every space shared
    /// in files from before favorites became per space, which SidebarStore splits up on load.
    public static let sharedFavoritesSpaceID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    private enum CodingKeys: String, CodingKey { case favorites, pinned, today }
    private enum SpaceKeys: String, CodingKey { case spaceID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = c.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "No container kind"))
        }
        let s = try c.nestedContainer(keyedBy: SpaceKeys.self, forKey: key)
        switch key {
        case .favorites: self = .favorites(spaceID: try s.decodeIfPresent(UUID.self, forKey: .spaceID) ?? Self.sharedFavoritesSpaceID)
        case .pinned: self = .pinned(spaceID: try s.decode(UUID.self, forKey: .spaceID))
        case .today: self = .today(spaceID: try s.decode(UUID.self, forKey: .spaceID))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let key: CodingKeys
        switch self {
        case .favorites: key = .favorites
        case .pinned: key = .pinned
        case .today: key = .today
        }
        var s = c.nestedContainer(keyedBy: SpaceKeys.self, forKey: key)
        try s.encode(spaceID, forKey: .spaceID)
    }
}

public struct TabData: Codable, Equatable {
    /// Where the tab currently is. Restored on relaunch.
    public var url: String
    /// The "home" of the tab. For pinned tabs this is what reset returns to;
    /// for today tabs it is just the URL the tab was created with.
    public var savedURL: String
    /// Last known page title.
    public var savedTitle: String
    public var muted: Bool = false
    public var timeLastActiveAt: Date?
    public var activeTabBeforeCreationID: UUID?
    /// The tab a link opened this one from (Arc: referrerID). Back with no page behind closes this
    /// tab and shows that one (BackToReferrer, #273). Saved, as the page's history is (PageHistory).
    public var referrerID: UUID?
    /// Favicon cache key: the host, then the page's own icon once it loads (FaviconKey, #211).
    public var faviconKey: String?
    /// Favicon cache key of an image the user picked; wins over the site's favicon.
    public var customIconKey: String?
    /// Favorite tile background as "#RRGGBB". nil is the theme's tile fill.
    public var tileColor: String?
    /// The live folder item this tab shows (Arc: liveItemID.url), e.g. a pull request URL.
    public var liveItemURL: String?
    /// Line under the title that the live folder writes (a pull request's author).
    public var liveSubtitle: String?
    /// When its pull request left the live folder's results; the tab goes after a grace period.
    public var liveGoneAt: Date?
    /// The page's toolbar colour as last reported (TabRuntime.themeColor). A slept or restored
    /// tab's toolbar keeps it while the page loads again, as Arc's does.
    public var themeColor: String?
    /// A pinned tab's own page title (Arc: resetTabTitle), last reported while the tab was on it.
    /// Going back to the pinned page shows it again before the page loads (GitHub #139).
    public var homeTitle: String?

    public var iconKey: String? { customIconKey ?? faviconKey }

    /// A title the page reported. On a pinned tab's own page it is also the home's name.
    public mutating func noteTitle(_ title: String, pinned: Bool) {
        savedTitle = title
        if pinned, url == savedURL, !title.isEmpty { homeTitle = title }
    }

    /// The current page becomes the home (pinning it, Replace Pinned URL with Current).
    public mutating func makeCurrentPageHome() {
        savedURL = url
        homeTitle = savedTitle.isEmpty ? nil : savedTitle
    }

    /// Back to the pinned page (Arc: resetTab): its name and favicon come back with it, not the
    /// last page's. A home whose title was never seen keeps the last one until its page reports.
    public mutating func returnHome() {
        guard url != savedURL else { return }
        url = savedURL
        if let homeTitle { savedTitle = homeTitle }
        faviconKey = FaviconKey.key(after: faviconKey, goingTo: savedURL)
    }

    public init(url: String, title: String = "") {
        self.url = url
        self.savedURL = url
        self.savedTitle = title
        self.faviconKey = URL(string: url)?.host
    }

    /// The line under the tab's title in the sidebar. Arc 1.171 (TabCellState.subtitle) has only
    /// two: the host and port of a site in developer mode (GitHub #88), else a live folder pull
    /// request's author. A pinned tab that left its page shows Arc's slash, never its host (#139).
    public func sidebarSubtitle(developerMode: Bool) -> String? {
        if developerMode, let u = URL(string: url), let host = u.host?.replacingOccurrences(of: "www.", with: "") {
            return u.port.map { "\(host):\($0)" } ?? host
        }
        if let liveSubtitle, URL(string: url)?.host == "github.com" { return liveSubtitle }
        return nil
    }
}

/// Arc's SidebarSplitViewData: a split is a sidebar item whose children are
/// the pane tabs (in pane order). Widths are stored as factors per child.
public struct SplitData: Codable, Equatable {
    public var widthFactors: [UUID: Double] = [:]
    public var orientation: SplitOrientation = .horizontal
    /// The pane that has keyboard focus (Arc: focusItemID).
    public var focusTabID: UUID?
    public var timeLastActiveAt: Date?
    /// Arc's Change Icon… on a split (customInfo.iconType, #600): an emoji, or an SF Symbol from the
    /// picker's Icon tab. With one, the row shows it and the name (or "N Tabs") instead of the panes.
    public var emoji: String?
    public var symbol: String?

    /// The icon as the picker gives it; `.none` clears it. A picture isn't offered for a split.
    public var icon: SpaceIcon {
        get { SpaceIcon(emoji: emoji ?? "", symbol: symbol) }
        set {
            emoji = newValue.emoji.isEmpty ? nil : newValue.emoji
            symbol = newValue.symbol
        }
    }

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        widthFactors = try c.decodeIfPresent([UUID: Double].self, forKey: .widthFactors) ?? [:]
        orientation = try c.decodeIfPresent(SplitOrientation.self, forKey: .orientation) ?? .horizontal
        focusTabID = try c.decodeIfPresent(UUID.self, forKey: .focusTabID)
        timeLastActiveAt = try c.decodeIfPresent(Date.self, forKey: .timeLastActiveAt)
        emoji = try c.decodeIfPresent(String.self, forKey: .emoji)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
    }
}

public enum SplitOrientation: String, Codable, Sendable {
    /// Panes side by side (Arc's default).
    case horizontal
    /// Panes stacked top to bottom.
    case vertical
}

/// A fixed folder glyph colour, for when the theme's own doesn't read well.
public enum FolderIconStyle: String, Codable, CaseIterable {
    case white, black
}

public enum ItemData: Codable, Equatable {
    case tab(TabData)
    case folder
    case container(ContainerKind)
    case split(SplitData)
}

public struct SidebarItem: Identifiable, Codable, Equatable {
    public var id: UUID
    public var parentID: UUID?
    /// Custom title set by renaming. nil means "use the page title".
    public var title: String?
    public var children: [UUID]
    public var isUnread: Bool
    public var createdAt: Date
    public var data: ItemData
    /// A folder's glyph colour; nil is Auto (it follows the theme).
    public var folderIcon: FolderIconStyle? = nil
    /// The symbol picked with Change Icon… (Arc's folder icon picker). A key of its own, beside
    /// `folderIcon`, so a Cra that predates symbols still reads the file.
    public var folderSymbol: FolderSymbol? = nil
    /// Set on a folder that fills itself (Arc: list.automaticLiveFolderData).
    public var liveFolder: LiveFolderData? = nil
    /// A Today folder shown as a group header, as Tidy Tabs makes them (Arc: SidebarItemData.tabGroup,
    /// its title in `title`). Kept on a folder so a Cra that predates groups still reads the file.
    public var tabGroup: Bool? = nil
    /// A folder ⌘-clicked links made (Settings ▸ Links ▸ "Group links you ⌘-click", after Dia, `LinkGroupFolder`): it
    /// goes away by itself when one tab is left in it, and renaming it keeps it for good. Saved only when set, so a
    /// Cra that predates it reads the folder as a plain one.
    public var linkGroup: Bool? = nil
    /// The pinned tab or favorite whose ⌘-clicked links a link group holds (#999): it stays where it is, so its later
    /// links find their group by this. nil for a group a Today tab started (that tab is in it). Saved only when set.
    public var linkGroupSource: UUID? = nil

    public init(id: UUID, parentID: UUID?, title: String?, children: [UUID], isUnread: Bool, createdAt: Date, data: ItemData,
                folderIcon: FolderIconStyle? = nil, folderSymbol: FolderSymbol? = nil, liveFolder: LiveFolderData? = nil, tabGroup: Bool? = nil) {
        self.id = id
        self.parentID = parentID
        self.title = title
        self.children = children
        self.isUnread = isUnread
        self.createdAt = createdAt
        self.data = data
        self.folderIcon = folderIcon
        self.folderSymbol = folderSymbol
        self.liveFolder = liveFolder
        self.tabGroup = tabGroup
    }

    private enum CodingKeys: String, CodingKey {
        case id, parentID, title, children, isUnread, createdAt, data, folderIcon, folderSymbol, liveFolder, pluginFolder, tabGroup, linkGroup, linkGroupSource
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        children = try c.decode([UUID].self, forKey: .children)
        isUnread = try c.decode(Bool.self, forKey: .isUnread)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        data = try c.decode(ItemData.self, forKey: .data)
        folderIcon = try c.decodeIfPresent(FolderIconStyle.self, forKey: .folderIcon)
        folderSymbol = try c.decodeIfPresent(FolderSymbol.self, forKey: .folderSymbol)
        liveFolder = try c.decodeIfPresent(LiveFolderData.self, forKey: .pluginFolder)
            ?? c.decodeIfPresent(LiveFolderData.self, forKey: .liveFolder)
        tabGroup = try c.decodeIfPresent(Bool.self, forKey: .tabGroup)
        linkGroup = try c.decodeIfPresent(Bool.self, forKey: .linkGroup)
        linkGroupSource = try c.decodeIfPresent(UUID.self, forKey: .linkGroupSource)
    }

    /// A folder from a plugin with no GitHub or GitLab source of its own (Jira, an installed plugin)
    /// is saved under `pluginFolder`: Cra 0.1.37 and older fail the whole sidebar.json on a
    /// `liveFolder` source they don't know, and read this key's folder as a plain one with its tabs.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(children, forKey: .children)
        try c.encode(isUnread, forKey: .isUnread)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(data, forKey: .data)
        try c.encodeIfPresent(folderIcon, forKey: .folderIcon)
        try c.encodeIfPresent(folderSymbol, forKey: .folderSymbol)
        try c.encodeIfPresent(liveFolder, forKey: liveFolder?.source == .plugin ? .pluginFolder : .liveFolder)
        try c.encodeIfPresent(tabGroup, forKey: .tabGroup)
        try c.encodeIfPresent(linkGroup, forKey: .linkGroup)
        try c.encodeIfPresent(linkGroupSource, forKey: .linkGroupSource)
    }

    public var tab: TabData? {
        if case .tab(let t) = data { return t }
        return nil
    }
    public var isTab: Bool { tab != nil }
    public var isFolder: Bool { if case .folder = data { return true }; return false }
    public var isLiveFolder: Bool { isFolder && liveFolder != nil }
    public var isTabGroup: Bool { isFolder && tabGroup == true }
    public var isLinkGroup: Bool { isFolder && linkGroup == true }
    public var split: SplitData? {
        if case .split(let s) = data { return s }
        return nil
    }
    public var isSplit: Bool { split != nil }
    /// A tab with no page yet: Arc's empty split pane ("Search or Enter URL…").
    public var isEmptyTab: Bool { tab.map { $0.url.isEmpty || $0.url == "about:blank" } ?? false }
    public var container: ContainerKind? {
        if case .container(let c) = data { return c }
        return nil
    }

    /// What the sidebar shows: the custom name wins over the page title,
    /// which wins over the host.
    public var displayTitle: String {
        if let t = title, !t.isEmpty { return t }
        if let tab {
            if isEmptyTab { return "New Tab" }
            if !tab.savedTitle.isEmpty { return tab.savedTitle }
            if let host = URL(string: tab.url)?.host { return host }
            return tab.url
        }
        if isSplit { return "Split View" }
        return "Untitled"
    }

    public static func split(parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .split(SplitData()))
    }

    public static func tab(_ url: String, title: String = "", parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .tab(TabData(url: url, title: title)))
    }

    public static func folder(_ name: String, parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: name, children: [], isUnread: false,
                    createdAt: Date(), data: .folder)
    }

    public static func tabGroup(_ name: String, parent: UUID?) -> SidebarItem {
        SidebarItem(id: UUID(), parentID: parent, title: name, children: [], isUnread: false,
                    createdAt: Date(), data: .folder, tabGroup: true)
    }

    public static func container(_ kind: ContainerKind, id: UUID = UUID()) -> SidebarItem {
        SidebarItem(id: id, parentID: nil, title: nil, children: [], isUnread: false,
                    createdAt: Date(), data: .container(kind))
    }
}

public struct Space: Identifiable, Codable, Equatable {
    /// User-entered Space names are short labels. Count Swift Characters so a composed emoji or
    /// non-Latin character consumes one place rather than its UTF-8 byte count.
    public static let maximumTitleLength = 60

    public var id: UUID
    public var title: String {
        didSet { title = Self.limitedTitle(title) }
    }
    public var emoji: String
    public var theme: SpaceTheme
    public var favoritesContainerID: UUID
    public var pinnedContainerID: UUID
    public var todayContainerID: UUID
    public var createdAt: Date
    /// The profile its pages load in (Arc: SpaceModel.profile); nil is the Default profile.
    public var profileID: UUID?
    /// An SF Symbol from the Icon tab of Arc's icon picker, shown instead of `emoji` (then empty).
    public var symbol: String? = nil
    /// A picture the user gave as the space's icon (PNG bytes, already scaled small), shown instead
    /// of `emoji` and `symbol` (then empty). Not in Arc.
    public var iconImage: Data? = nil
    /// The largest `iconImage` a sidebar.json may carry. The app stores a 96 px PNG, at most ~37 KB.
    public static let maxIconImageBytes = 256 * 1024
    /// The Blank Window this space belongs to (Arc: a `standalone` sidebar container keyed by its
    /// window). Such a space is in no window's space list and goes when its window closes (BlankWindow).
    public var standaloneWindowID: UUID? = nil
    /// GitHub #306, not in Arc (one engine per profile there): the Chromium keyword of the engine
    /// the command bar searches in this space; nil searches the profile's default.
    public var searchEngine: String? = nil

    public init(id: UUID, title: String, emoji: String, theme: SpaceTheme, favoritesContainerID: UUID, pinnedContainerID: UUID,
                todayContainerID: UUID, createdAt: Date, profileID: UUID? = nil, symbol: String? = nil, standaloneWindowID: UUID? = nil,
                iconImage: Data? = nil) {
        self.id = id
        self.title = Self.limitedTitle(title)
        self.emoji = emoji
        self.theme = theme
        self.favoritesContainerID = favoritesContainerID
        self.pinnedContainerID = pinnedContainerID
        self.todayContainerID = todayContainerID
        self.createdAt = createdAt
        self.profileID = profileID
        self.symbol = symbol
        self.standaloneWindowID = standaloneWindowID
        self.iconImage = iconImage
    }

    public mutating func rename(to title: String) { self.title = Self.limitedTitle(title) }

    public static func limitedTitle(_ title: String) -> String {
        title.count <= maximumTitleLength ? title : String(title.prefix(maximumTitleLength))
    }
}

/// Arc's Profiles: logins, cookies, site storage and Chromium's own data kept apart
/// from the Default profile. Any number of spaces can use one.
public struct BrowserProfile: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// Chromium's folder for it, next to Default under AppPaths.chromiumCache.
    public var directoryName: String { "Profile \(id.uuidString)" }
}

/// A profile's favorites list (Arc: StorableSidebar.topAppsContainerIDs, profile → container).
public struct ProfileFavorites: Codable, Equatable {
    /// nil is the Default profile.
    public var profileID: UUID?
    public var containerID: UUID

    public init(profileID: UUID?, containerID: UUID) {
        self.profileID = profileID
        self.containerID = containerID
    }
}

public struct SidebarDocument: Codable, Equatable {
    public var version: Int = 1
    public var spaceOrder: [UUID]
    public var spaces: [Space]
    /// The favorites container all spaces shared in older files. Only read, to
    /// split it up between the spaces; new files leave it out.
    public var favoritesContainerID: UUID?
    public var items: [SidebarItem]
    /// Profiles besides Default (missing in files from before profiles).
    public var profiles: [BrowserProfile]?
    /// The Default profile's name once renamed (ProfileNames, #666); missing while it is "Default".
    public var defaultProfileName: String?
    /// Arc's favorites per profile (topApps{profile}), with AppSettings.sharedFavorites on: the
    /// list each profile's spaces show. A list outlives its spaces, as in Arc (#154).
    public var profileFavorites: [ProfileFavorites]?

    public init(version: Int = 1, spaceOrder: [UUID], spaces: [Space], favoritesContainerID: UUID? = nil, items: [SidebarItem],
                profiles: [BrowserProfile]? = nil, profileFavorites: [ProfileFavorites]? = nil, defaultProfileName: String? = nil) {
        self.version = version
        self.spaceOrder = spaceOrder
        self.spaces = spaces
        self.favoritesContainerID = favoritesContainerID
        self.items = items
        self.profiles = profiles
        self.profileFavorites = profileFavorites
        self.defaultProfileName = defaultProfileName
    }

    public static func fresh() -> SidebarDocument {
        let built = SidebarEdits.newSpace(title: "Personal", emoji: "🌱", theme: SpaceTheme.presets[0], now: Date())
        return SidebarDocument(spaceOrder: [built.space.id], spaces: [built.space], items: built.containers)
    }
}

public enum ArchiveReason: String, Codable {
    case manual, auto, clear, spaceDeleted
}

public struct ArchivedItem: Codable, Identifiable, Equatable {
    public var id: UUID { item.id }
    public var archivedAt: Date
    public var reason: ArchiveReason
    public var sourceSpaceID: UUID?
    public var wasPinned: Bool
    public var item: SidebarItem
    /// Closed from a Little Window (Arc: archive source `littleArc`); never
    /// had a place in the sidebar, so restoring puts it in the focused space.
    public var fromLittleWindow: Bool? = nil
    /// The folder it was closed out of (live folders too) and its place there:
    /// restoring puts it back while that folder is still in the space.
    public var sourceFolderID: UUID? = nil
    /// Its place in that folder, or right in Today or Pinned when it had no folder (⇧⌘T puts
    /// it back there; Arc 1.176.0 does so in Today). An older Cra wrote it for a folder only.
    public var sourceIndex: Int? = nil
    /// The profile a Little Window's page was on (CommandBarProfileScope.key), which has no space to tell it (#1019):
    /// the command bar suggests it on that profile only. nil for a tab closed in a space, and for a Little Window's
    /// page archived before Cra kept it, which is suggested everywhere as before.
    public var sourceProfile: String? = nil

    public init(archivedAt: Date, reason: ArchiveReason, sourceSpaceID: UUID?, wasPinned: Bool, item: SidebarItem,
                fromLittleWindow: Bool? = nil, sourceFolderID: UUID? = nil, sourceIndex: Int? = nil, sourceProfile: String? = nil) {
        self.archivedAt = archivedAt
        self.reason = reason
        self.sourceSpaceID = sourceSpaceID
        self.wasPinned = wasPinned
        self.item = item
        self.fromLittleWindow = fromLittleWindow
        self.sourceFolderID = sourceFolderID
        self.sourceIndex = sourceIndex
        self.sourceProfile = sourceProfile
    }
}

extension Space {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        // A name saved before the limit, or by another Mac, loads as it was: the limit applies where a
        // name is typed, and menus abbreviate a long one (SpaceMenuTitle), so loading never rewrites it.
        title = try c.decode(String.self, forKey: .title)
        emoji = try c.decode(String.self, forKey: .emoji)
        theme = try c.decode(SpaceTheme.self, forKey: .theme)
        // Spaces saved while favorites were shared get a container on load (SidebarStore.repair).
        favoritesContainerID = try c.decodeIfPresent(UUID.self, forKey: .favoritesContainerID) ?? UUID()
        pinnedContainerID = try c.decode(UUID.self, forKey: .pinnedContainerID)
        todayContainerID = try c.decode(UUID.self, forKey: .todayContainerID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        profileID = try c.decodeIfPresent(UUID.self, forKey: .profileID)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        // A picture is a small PNG the app made (SpaceIconImage). Bytes far past that size came from
        // somewhere else (a hand-edited or synced file) and are dropped rather than decoded.
        iconImage = try c.decodeIfPresent(Data.self, forKey: .iconImage).flatMap { $0.count <= Space.maxIconImageBytes ? $0 : nil }
        standaloneWindowID = try c.decodeIfPresent(UUID.self, forKey: .standaloneWindowID)
        searchEngine = try c.decodeIfPresent(String.self, forKey: .searchEngine)
        // Edit Space… → Save in 0.1.31 and older wrote 🌱 beside a space's symbol, and the sidebar
        // drew both stacked (#205). The symbol was the space's icon, so the emoji beside it goes.
        if symbol?.isEmpty == false { emoji = "" }
        if iconImage?.isEmpty == false { emoji = ""; symbol = nil }
    }
}

extension TabData {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        savedURL = try c.decodeIfPresent(String.self, forKey: .savedURL) ?? url
        savedTitle = try c.decodeIfPresent(String.self, forKey: .savedTitle) ?? ""
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        timeLastActiveAt = try c.decodeIfPresent(Date.self, forKey: .timeLastActiveAt)
        activeTabBeforeCreationID = try c.decodeIfPresent(UUID.self, forKey: .activeTabBeforeCreationID)
        referrerID = try c.decodeIfPresent(UUID.self, forKey: .referrerID)
        faviconKey = try c.decodeIfPresent(String.self, forKey: .faviconKey) ?? URL(string: url)?.host
        customIconKey = try c.decodeIfPresent(String.self, forKey: .customIconKey)
        tileColor = try c.decodeIfPresent(String.self, forKey: .tileColor)
        liveItemURL = try c.decodeIfPresent(String.self, forKey: .liveItemURL)
        liveSubtitle = try c.decodeIfPresent(String.self, forKey: .liveSubtitle)
        liveGoneAt = try c.decodeIfPresent(Date.self, forKey: .liveGoneAt)
        themeColor = try c.decodeIfPresent(String.self, forKey: .themeColor)
        homeTitle = try c.decodeIfPresent(String.self, forKey: .homeTitle)
    }
}
