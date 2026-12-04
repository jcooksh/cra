import Foundation

enum DesktopModelSmoke {
    static func run(result: URL, fixture: URL?, windowsPreviewFixture: URL? = nil) throws -> Bool {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Cra model smoke \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks: [String: Bool] = [:]
        if let fixture {
            let original = try Data(contentsOf: fixture)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let recorded = try decoder.decode(SidebarDocument.self, from: original)
            let imported = DesktopSidebar(document: recorded)
            let roundTrip = imported.document
            checks["macSidebarTreeCompatibility"] = (recorded.spaces == roundTrip.spaces && recorded.spaceOrder == roundTrip.spaceOrder
                && Set(recorded.items.map(\.id)) == Set(roundTrip.items.map(\.id))
                && recorded.items.allSatisfy { imported.item($0.id) == $0 })
            checks["macFixtureRendersTabRows"] = imported.orderedSpaces.contains { !imported.tabs(in: $0.id).isEmpty }
            var legacy = try JSONSerialization.jsonObject(with: original) as? [String: Any] ?? [:]
            if var spaces = legacy["spaces"] as? [[String: Any]], !spaces.isEmpty {
                spaces[0].removeValue(forKey: "favoritesContainerID")
                legacy["spaces"] = spaces
            }
            if var items = legacy["items"] as? [[String: Any]], let index = items.firstIndex(where: {
                ($0["data"] as? [String: Any])?["tab"] != nil
            }), var data = items[index]["data"] as? [String: Any], var tab = data["tab"] as? [String: Any],
               var content = tab["_0"] as? [String: Any] {
                content.removeValue(forKey: "muted")
                content.removeValue(forKey: "savedURL")
                tab["_0"] = content
                data["tab"] = tab
                items[index]["data"] = data
                legacy["items"] = items
            }
            let older = try decoder.decode(SidebarDocument.self, from: JSONSerialization.data(withJSONObject: legacy))
            checks["legacyCodableDefaults"] = older.spaces.count == recorded.spaces.count
                && older.items.first(where: \.isTab)?.tab?.muted == false
        }

        let workspace = DesktopSidebar()
        let space = workspace.makeSpace(title: "Research")
        let pin = workspace.openTab(url: "https://example.org/original", title: "Original")
        workspace.setPinned(pin.id, true)
        workspace.recordNavigation(pin.id, url: "https://example.org/another", title: "Another page")
        checks["pinKeepsHome"] = workspace.item(pin.id)?.tab?.savedURL == "https://example.org/original"
            && workspace.item(pin.id)?.tab?.url == "https://example.org/another"
        checks["pinResetsToHome"] = workspace.resetPinned(pin.id) == "https://example.org/original"
            && workspace.item(pin.id)?.tab?.savedTitle == "Original"

        let open = workspace.openTab(url: "https://example.org/open", title: "Open")
        let other = workspace.openTab(url: "https://example.org/other", title: "Other")
        workspace.selectTab(open.id)
        workspace.closeTab(open.id)
        checks["closeArchivesAndSelectsSuccessor"] = workspace.archive.first?.id == open.id && workspace.selectedTab?.id == other.id
        let restored = workspace.restoreLast()
        checks["restoreKeepsTabIdentityAndPosition"] = restored?.id == open.id
            && workspace.children(of: space.todayContainerID).map(\.id) == [other.id, open.id]
        workspace.closeTab(pin.id)
        checks["closeKeepsPinAndRestoresIt"] = workspace.isPinned(pin.id) && workspace.restoreLast()?.id == pin.id

        let split = workspace.splitTabs(open.id, other.id)
        checks["sharedSplitTree"] = split?.children == [open.id, other.id] && workspace.selectedSplit?.id == split?.id
        if let split { workspace.separateSplit(split.id) }
        let folder = workspace.makeFolder(title: "Reading")
        if let folder { workspace.moveTab(pin.id, toFolder: folder.id) }
        checks["pinInsideFolder"] = workspace.isPinned(pin.id) && workspace.item(pin.id)?.parentID == folder?.id
        workspace.selectTab(pin.id)

        try workspace.save(to: root)
        let relaunched = try DesktopSidebar(directory: root)
        let copy = root.appendingPathComponent("round trip", isDirectory: true)
        try relaunched.save(to: copy)
        let first = try Data(contentsOf: root.appendingPathComponent("sidebar.json"))
        let second = try Data(contentsOf: copy.appendingPathComponent("sidebar.json"))
        checks["workspaceAndSelectionPersist"] = first == second
            && relaunched.activeSpace.id == space.id && relaunched.selectedTab?.id == pin.id

        let commands = DesktopSidebar()
        let existing = commands.openTab(url: "https://www.example.org/pinned/", title: "Existing page")
        _ = commands.openTab(url: "https://example.net", title: "Current page")
        var history: [String: HistoryEntry] = [:]
        HistoryEntry.recordVisit(url: "https://example.org/pinned", title: "Older page", profile: nil, in: &history)
        HistoryEntry.recordVisit(url: "https://other.example/history", title: "A browser visit", profile: nil, in: &history)
        let bar = DesktopCommandBar(workspace: commands, engine: .bing, history: Array(history.values))
        let completion = bar.suggestions(for: "example.org/p")
        let host = bar.suggestions(for: "exampl")
        checks["commandBarCompletesAndSwitchesTabs"] = host.inlineCompletion == "example.org/pinned"
            && host.rows.first?.action == .selectTab(existing.id) && completion.inlineCompletion == nil
            && !host.rows.contains { $0.action == .navigate("https://example.org/pinned") }
        checks["commandBarUsesSharedTypedRouting"] = bar.suggestions(for: "localhost:3000").rows.first?.action == .navigate("http://localhost:3000")
            && bar.suggestions(for: "a new query").rows.first?.action == .search("https://www.bing.com/search?q=a%20new%20query")
        let privateBar = DesktopCommandBar(workspace: commands, privateBrowsing: true, history: Array(history.values))
        checks["commandBarHistoryRespectsPrivateWindows"] = bar.suggestions(for: "browser visit").rows.contains { $0.action == .navigate("https://other.example/history") }
            && !privateBar.suggestions(for: "browser visit").rows.contains { $0.action == .navigate("https://other.example/history") }

        if let windowsPreviewFixture {
            let previewCopy = root.appendingPathComponent("preview", isDirectory: true)
            try FileManager.default.createDirectory(at: previewCopy, withIntermediateDirectories: true)
            let legacy = previewCopy.appendingPathComponent("windows-sidebar.json")
            let original = try Data(contentsOf: windowsPreviewFixture)
            try original.write(to: legacy)
            let migrated = try DesktopSidebar(directory: previewCopy)
            let untouched = try Data(contentsOf: legacy) == original
            let workspace = migrated.activeSpace
            checks["previewWorkspaceMigrates"] = untouched && migrated.orderedSpaces.map(\.title) == ["Personal", "Work"]
                && workspace.profileID?.uuidString == "20000000-0000-0000-0000-000000000001"
                && migrated.selectedTab?.id.uuidString == "30000000-0000-0000-0000-000000000006"
                && migrated.selectedSplit?.children.count == 2
                && migrated.children(of: workspace.favoritesContainerID).map(\.displayTitle) == ["First favourite", "Second favourite"]
                && migrated.children(of: workspace.todayContainerID).map(\.displayTitle) == ["First Today", "Second Today"]
                && migrated.archive.first?.sourceFolderID?.uuidString == "40000000-0000-0000-0000-000000000002"
            try Data("incomplete legacy data".utf8).write(to: legacy)
            let reopened = try DesktopSidebar(directory: previewCopy)
            checks["previewMigrationRunsOnce"] = reopened.document == migrated.document
                && reopened.selectedTab == migrated.selectedTab && reopened.archive == migrated.archive
        }
        let passed = checks.values.allSatisfy { $0 }
        let data = try JSONSerialization.data(withJSONObject: ["passed": passed, "checks": checks], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: result, options: .atomic)
        return passed
    }
}
