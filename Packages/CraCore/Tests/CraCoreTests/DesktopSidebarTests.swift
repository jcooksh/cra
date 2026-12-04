import CraCore
import Foundation
import Testing

struct DesktopSidebarTests {
    @Test func sharedDocumentRestoresAndKeepsSelectionAcrossRelaunch() throws {
        let state = DesktopSidebar()
        let first = state.activeSpace
        let second = state.makeSpace(title: "Research")
        let pin = state.openTab(url: "https://example.org/home", title: "Home")
        state.setPinned(pin.id, true)
        state.recordNavigation(pin.id, url: "https://example.org/other", title: "Other")
        #expect(state.resetPinned(pin.id) == "https://example.org/home")
        #expect(state.item(pin.id)?.tab?.savedTitle == "Home")
        state.selectSpace(first.id)
        #expect(state.selectedTab == nil)
        state.selectSpace(second.id)
        #expect(state.selectedTab?.id == pin.id)
        state.closeTab(pin.id)
        #expect(state.archive.isEmpty)
        #expect(state.restoreLast()?.id == pin.id)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try state.save(to: directory)
        let saved = try DesktopSidebar(directory: directory)
        #expect(saved.activeSpace.id == second.id)
        #expect(saved.selectedTab?.id == pin.id)
        #expect(saved.tabs().map(\.id) == [pin.id])
    }

    @Test func foldersAndSplitsKeepTheirTabIdentities() throws {
        let state = DesktopSidebar()
        let a = state.openTab(url: "https://example.org/a")
        let b = state.openTab(url: "https://example.org/b")
        let split = try #require(state.splitTabs(b.id, a.id, orientation: .vertical))
        #expect(state.selectedSplit?.split?.orientation == .vertical)
        #expect(state.children(of: split.id).map(\.id) == [b.id, a.id])
        state.closeTab(b.id)
        #expect(state.selectedTab?.id == a.id)
        #expect(state.item(split.id) == nil)
        #expect(state.restoreLast()?.id == b.id)
        let secondSplit = try #require(state.splitTabs(a.id, b.id))
        state.setPinned(a.id, true)
        #expect(state.isPinned(secondSplit.id) && state.isPinned(a.id) && state.isPinned(b.id))
        state.separateSplit(a.id)
        let folder = try #require(state.makeFolder(title: "Projects"))
        let nested = try #require(state.makeFolder(title: "Open", parent: folder.id))
        state.moveTab(a.id, toFolder: nested.id)
        #expect(state.item(a.id)?.parentID == nested.id)
        state.renameItem(nested.id, title: "Read later")
        state.removeTab(a.id)
        #expect(state.restoreArchived(a.id)?.parentID == nested.id)
        state.dissolveFolder(nested.id)
        #expect(state.item(a.id)?.parentID == folder.id)
        state.setFavorite(a.id, true)
        #expect(state.isFavorite(a.id))
    }

    @Test func todayArchiveUsesIdleTimeAndDoesNotTakeTheOpenTab() {
        let state = DesktopSidebar()
        let fresh = state.openTab(url: "about:blank")
        state.closeTab(fresh.id)
        #expect(state.archive.isEmpty)
        let idle = state.openTab(url: "https://example.org/idle")
        let stillOpen = state.openTab(url: "https://example.org/open")
        #expect(state.autoArchive(after: 60, now: Date().addingTimeInterval(90)) == [idle.id])
        #expect(state.archive.first?.id == idle.id)
        #expect(state.archive.first?.reason == .auto)
        #expect(state.selectedTab?.id == stillOpen.id)
    }

    @Test func automaticArchiveSeparatesProfilesAndReturnsAllClosedPages() {
        let state = DesktopSidebar()
        let stale = state.openTab(url: "https://example.org/stale")
        let blank = state.openTab(url: "about:blank")
        let pinned = state.openTab(url: "https://example.org/pinned")
        state.setPinned(pinned.id, true)
        let visible = state.openTab(url: "https://example.org/visible")
        let selected = state.openTab(url: "https://example.org/current")
        let profile = state.addProfile(name: "Late shift")
        let space = state.makeSpace(title: "Work", emoji: "", theme: nil, profileID: profile.id)
        let slower = state.openTab(url: "https://example.org/slower")
        let workSelected = state.openTab(url: "https://example.org/work")
        let overrides = [profile.id.uuidString: AutoArchiveChoice.never.stored]
        let now = Date().addingTimeInterval(13 * 3600)

        let removed = state.autoArchive(now: now, preserving: [visible.id]) { id in
            AutoArchive.choice(profileID: id, stored: overrides)
        }
        #expect(removed == [blank.id, stale.id])
        #expect(state.archive.map(\.id) == [stale.id])
        #expect(state.archive.first?.reason == .auto)
        #expect(state.item(pinned.id) != nil && state.item(visible.id) != nil && state.item(selected.id) != nil)
        #expect(state.activeSpace.id == space.id && state.selectedTab?.id == workSelected.id)
        #expect(state.item(slower.id) != nil)

        #expect(state.autoArchive(now: now, preserving: [visible.id]) == [slower.id])
        #expect(state.item(slower.id) == nil)
        #expect(state.item(workSelected.id) != nil)
    }

    @Test func portableImportsUseCoreReadersAndCanRepeat() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sidebar = try Data(contentsOf: path.appendingPathComponent("Tests/Fixtures/Arc/StorableSidebar.json"))
        let archive = try Data(contentsOf: path.appendingPathComponent("Tests/Fixtures/Arc/StorableArchiveItems.json"))
        let state = DesktopSidebar()
        let imported = try state.importArc(sidebar: sidebar, archive: archive)
        #expect(imported > 0)
        #expect(state.orderedSpaces.contains { $0.title == "Work" && $0.profileID != nil })
        #expect(state.archive.count == 2)
        #expect(try state.importArc(sidebar: sidebar, archive: archive) == 0)

        let html = Data("<DL><p><DT><H3>Research</H3><DL><p><DT><A HREF='https://example.org/articles'>Articles</A></DL></DL>".utf8)
        #expect(try state.importBookmarksHTML(html) == 1)
        #expect(try state.importBookmarksHTML(html) == 0)
        let profile = path.appendingPathComponent("Tests/Fixtures/Chromium/Default")
        let bookmarks = try Data(contentsOf: profile.appendingPathComponent("Bookmarks"))
        let session = try Data(contentsOf: profile.appendingPathComponent("Sessions/Session_13300000000000000"))
        #expect(state.importChromiumContents(bookmarks: bookmarks, session: session) > 1)
    }

    @Test func windowsPreviewMigrationKeepsTheSharedWorkspaceAndOriginalFile() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/Windows/PreviewSidebar.json")
        let preview = try Data(contentsOf: fixture)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("windows-sidebar.json")
        try preview.write(to: source)

        let state = try DesktopSidebar(directory: directory)
        func id(_ group: String, _ suffix: String) throws -> UUID {
            try #require(UUID(uuidString: "\(group)000000-0000-0000-0000-00000000000\(suffix)"))
        }
        let firstSpace = try id("10", "1")
        let workSpace = try id("10", "2")
        let personal = try id("30", "1")
        let pin = try id("30", "4")
        let left = try id("30", "5")
        let right = try id("30", "6")
        let folder = try id("40", "1")
        let nested = try id("40", "2")
        let archive = try id("30", "9")
        let favoriteIDs = try [id("30", "2"), id("30", "7")]
        let todayIDs = try [id("30", "3"), id("30", "8")]
        #expect(state.orderedSpaces.map(\.id) == [firstSpace, workSpace])
        #expect(state.activeSpace.id == workSpace)
        #expect(state.activeSpace.profileID == (try id("20", "1")))
        #expect(state.document.profiles?.first?.name == "Work profile")
        #expect(state.activeSpace.theme.colors == ["#365261"])
        #expect(state.selectedTab?.id == right)
        #expect(state.selectedSplit?.split?.focusTabID == right)
        #expect(state.selectedSplit?.children == [left, right])
        #expect(state.children(of: state.activeSpace.favoritesContainerID).map(\.id) == favoriteIDs)
        #expect(state.children(of: state.activeSpace.todayContainerID).map(\.id) == todayIDs)
        #expect(state.children(of: state.activeSpace.pinnedContainerID).first?.id == folder)
        #expect(state.children(of: folder).map(\.id) == [nested])
        #expect(state.children(of: nested).map(\.id) == [pin])
        #expect(state.item(pin)?.tab?.savedURL == "https://example.org/pinned-home")
        #expect(state.item(pin)?.displayTitle == "My pinned tab")
        let format = ISO8601DateFormatter()
        #expect(state.item(pin)?.tab?.timeLastActiveAt == format.date(from: "2026-12-04T10:17:39Z"))
        #expect(state.archive.first?.id == archive)
        #expect(state.archive.first?.archivedAt == format.date(from: "2026-12-04T08:07:33Z"))
        #expect(state.archive.first?.sourceSpaceID == workSpace)
        #expect(state.archive.first?.sourceFolderID == nested)
        state.selectSpace(firstSpace)
        #expect(state.selectedTab?.id == personal)
        #expect(try Data(contentsOf: source) == preview)

        try Data("malformed preview".utf8).write(to: source)
        let canonical = directory.appendingPathComponent("sidebar.json")
        let before = try Data(contentsOf: canonical)
        let reopened = try DesktopSidebar(directory: directory)
        #expect(reopened.activeSpace.id == workSpace)
        #expect(reopened.selectedTab?.id == right)
        #expect(reopened.restoreArchived(archive)?.parentID == nested)
        #expect(try Data(contentsOf: canonical) == before)
    }

    @Test func invalidWindowsPreviewRemainsAvailableForRecovery() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("windows-sidebar.json")
        let original = Data("{\"spaces\":[".utf8)
        try original.write(to: source)
        #expect(throws: (any Error).self) { try DesktopSidebar(directory: directory) }
        #expect(try Data(contentsOf: source) == original)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("sidebar.json").path))
    }
}
