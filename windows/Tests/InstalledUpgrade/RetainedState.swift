import Foundation

/// Uses Cra's own models and profile stores inside the real installed updater
/// component. The full browser acceptance uses SidebarStore via its command file.
struct RetainedState {
    private let files = SidebarProfileFiles()
    private static let spaceID = UUID(uuidString: "D46CB23B-570D-489A-87C2-5D1020E98241")!
    private static let browserWindowID = UUID(uuidString: "B8082984-4920-41A4-8623-D781F939987F")!
    private static let privateWindowID = UUID(uuidString: "C6B9D146-B817-4CD5-8E96-708F1D483502")!
    private static let firstTabID = UUID(uuidString: "E85446E8-3D56-456F-A7CC-7DB149C4513C")!
    private static let secondTabID = UUID(uuidString: "09964078-BD30-49C3-A553-58F06A4919E7")!
    private static let name = "Installed Upgrade Space"

    static var settings: AppSettings {
        var settings = AppSettings()
        settings.sidebarSide = .right
        settings.tabHeight = 37
        return settings
    }

    func save(startURL: URL, settings: AppSettings) {
        var document = files.sidebar.load(or: SidebarDocument.fresh)
        let spaceID = Self.spaceID
        if document.spaceOrder.contains(spaceID) {
            files.settings.saveNow(settings)
            return
        }
        let favorites = SidebarItem.container(.favorites(spaceID: spaceID))
        let pinned = SidebarItem.container(.pinned(spaceID: spaceID))
        var today = SidebarItem.container(.today(spaceID: spaceID))
        var first = SidebarItem.tab(startURL.absoluteString, title: "First retained tab", parent: today.id)
        first.id = Self.firstTabID
        var second = SidebarItem.tab(startURL.deletingLastPathComponent().appendingPathComponent("second").absoluteString,
                                     title: "Second retained tab", parent: today.id)
        second.id = Self.secondTabID
        today.children = [first.id, second.id]
        let space = Space(id: spaceID, title: Self.name, emoji: "🗂", theme: SpaceTheme.presets[0],
                          favoritesContainerID: favorites.id, pinnedContainerID: pinned.id, todayContainerID: today.id,
                          createdAt: Date())
        document.spaceOrder.append(spaceID)
        document.spaces.append(space)
        document.items += [favorites, pinned, today, first, second]
        let windows = WindowPrefs(sidebarWidth: 401, windows: [
            WindowSession(id: Self.browserWindowID, focusedSpaceID: spaceID, selectedTabPerSpace: [spaceID: second.id],
                          sidebarVisible: false),
            WindowSession(id: Self.privateWindowID, isIncognito: true)
        ])
        files.sidebar.saveNow(document)
        files.saveWindows(windows, immediately: true)
        files.settings.saveNow(settings)
    }

    func verify(startURL: URL) -> Bool {
        var decoded = true
        let sidebar = files.sidebar.load { decoded = false; return .fresh() }
        let windows = files.windows.load { decoded = false; return WindowPrefs() }
        let settings = files.settings.load { decoded = false; return AppSettings() }
        guard decoded, sidebar.spaceOrder.count == 2, sidebar.spaceOrder.last == Self.spaceID,
              sidebar.spaces.first?.title == "Personal",
              let space = sidebar.spaces.first(where: { $0.id == Self.spaceID }), space.title == Self.name,
              let today = sidebar.items.first(where: { $0.id == space.todayContainerID }),
              today.children == [Self.firstTabID, Self.secondTabID],
              let first = sidebar.items.first(where: { $0.id == Self.firstTabID }),
              first.parentID == today.id && first.tab?.url == startURL.absoluteString && first.tab?.savedTitle == "First retained tab",
              let second = sidebar.items.first(where: { $0.id == Self.secondTabID }),
              second.parentID == today.id && second.tab?.url == startURL.deletingLastPathComponent().appendingPathComponent("second").absoluteString &&
                second.tab?.savedTitle == "Second retained tab",
              windows.sidebarWidth == 401, windows.windows.count == 1, let window = windows.windows.first,
              window.id == Self.browserWindowID && !window.isIncognito && !window.sidebarVisible,
              window.focusedSpaceID == Self.spaceID && window.selectedTabPerSpace[Self.spaceID] == Self.secondTabID
        else { return false }
        return settings.sidebarSide == .right && settings.tabHeight == 37
    }
}
