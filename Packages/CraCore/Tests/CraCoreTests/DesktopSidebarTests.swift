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
        state.autoArchive(after: 60, now: Date().addingTimeInterval(90))
        #expect(state.archive.first?.id == idle.id)
        #expect(state.archive.first?.reason == .auto)
        #expect(state.selectedTab?.id == stillOpen.id)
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
}
