import CraCore
import Foundation
import Testing

struct DesktopCommandBarTests {
    @Test func hostCompletionSwitchesToOpenTabAndDeduplicatesHistory() throws {
        let workspace = DesktopSidebar()
        let tab = workspace.openTab(url: "https://www.semrush.com/projects/", title: "Projects")
        workspace.setPinned(tab.id, true)
        let current = workspace.openTab(url: "https://example.org/current", title: "Current")
        let now = Date()
        let history = HistoryEntry(url: "https://semrush.com/projects", title: "Semrush", lastVisit: now, visitCount: 20)
        let bar = DesktopCommandBar(workspace: workspace, history: [history])

        let result = bar.suggestions(for: "semrush", now: now)
        #expect(result.inlineCompletion == "semrush.com/projects")
        #expect(result.rows.first?.action == .selectTab(tab.id))
        #expect(result.rows.first?.subtitle.contains("Pinned") == true)
        #expect(result.rows.map(\.id) == ["tab:\(tab.id)", "typed"])
        #expect(bar.suggestions(for: "").rows.map(\.action) == [.selectTab(tab.id)])
        #expect(!bar.suggestions(for: "current").rows.contains { $0.action == .selectTab(current.id) })
    }

    @Test func spacesAndTypedAddressesUseTheMacRoutingRules() {
        let workspace = DesktopSidebar()
        let first = workspace.activeSpace.id
        let space = workspace.makeSpace(title: "Finance")
        workspace.selectSpace(first)
        let bar = DesktopCommandBar(workspace: workspace, engine: .duckduckgo)

        #expect(bar.suggestions(for: " Finan  ").rows.first?.action == .selectSpace(space.id))
        #expect(bar.suggestions(for: "localhost:1234").rows.first?.action == .navigate("http://localhost:1234"))
        #expect(bar.suggestions(for: "cra://settings").rows.first?.action == .navigate("chrome://settings"))
        #expect(bar.suggestions(for: "3.14").rows.first?.action == .search("https://duckduckgo.com/?q=3.14"))
    }

    @Test func archiveAndHistoryRespectProfileScopeAndPrivateWindows() {
        let workspace = DesktopSidebar()
        let first = workspace.activeSpace.id
        let open = workspace.openTab(url: "https://example.org/open", title: "Blue open")
        let archived = workspace.openTab(url: "https://example.org/archive", title: "Blue archive")
        workspace.closeTab(archived.id)
        let profile = workspace.addProfile(name: "Work")
        let work = workspace.makeSpace(title: "Work", emoji: "", theme: nil, profileID: profile.id)
        var history = HistoryEntry(url: "https://example.org/visited", title: "Blue history", lastVisit: Date(), visitCount: 5)
        history.visited(in: nil)

        let otherProfile = DesktopCommandBar(workspace: workspace, history: [history]).suggestions(for: "blue").rows.map(\.action)
        #expect(otherProfile.contains(.selectTab(open.id)))
        #expect(!otherProfile.contains(.restoreArchive(archived.id)))
        #expect(!otherProfile.contains(.navigate(history.url)))
        #expect(!DesktopCommandBar(workspace: workspace, currentSpaceOnly: true).suggestions(for: "blue").rows.contains { $0.action == .selectTab(open.id) })

        workspace.selectSpace(first)
        let normal = DesktopCommandBar(workspace: workspace, history: [history]).suggestions(for: "blue").rows.map(\.action)
        #expect(normal.contains(.restoreArchive(archived.id)))
        #expect(normal.contains(.navigate(history.url)))
        let privateBar = DesktopCommandBar(workspace: workspace, privateBrowsing: true, history: [history])
        #expect(!privateBar.suggestions(for: "blue").rows.contains { $0.action == .restoreArchive(archived.id) || $0.action == .navigate(history.url) })
        #expect(!privateBar.suggestions(for: "work").rows.contains { $0.action == .selectSpace(work.id) })
    }

    @Test func sharedVisitRecordingKeepsProfileTitleCountAndNewestPages() throws {
        let firstVisit = Date(timeIntervalSince1970: 2000)
        let nextVisit = firstVisit.addingTimeInterval(10)
        let address = "https://example.org/shared"
        let profile = UUID()
        var history: [String: HistoryEntry] = [:]
        #expect(!HistoryEntry.recordVisit(url: "about:blank", title: "New tab", profile: nil, in: &history, now: firstVisit))
        #expect(HistoryEntry.recordVisit(url: address, title: "Shared page", profile: nil, in: &history, now: firstVisit))
        #expect(HistoryEntry.recordVisit(url: address, title: "", profile: profile, in: &history, now: nextVisit))
        let entry = try #require(history[address])
        #expect(entry.title == "Shared page" && entry.lastVisit == nextVisit && entry.visitCount == 2)
        #expect(entry.profiles == ["default", profile.uuidString])
        #expect(HistoryEntry.index([entry]) == history)

        for index in 0..<5_000 {
            let url = "https://example.org/\(index)"
            history[url] = HistoryEntry(url: url, title: "", lastVisit: firstVisit, visitCount: 1)
        }
        HistoryEntry.trim(&history)
        #expect(history.count == 5_000)
        #expect(history[address] == entry)
    }
}
