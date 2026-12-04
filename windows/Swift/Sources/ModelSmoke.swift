import Foundation

enum DesktopModelSmoke {
    static func run(result: URL, fixture: URL?) throws -> Bool {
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

        try workspace.save(to: root)
        let relaunched = try DesktopSidebar(directory: root)
        let copy = root.appendingPathComponent("round trip", isDirectory: true)
        try relaunched.save(to: copy)
        let first = try Data(contentsOf: root.appendingPathComponent("sidebar.json"))
        let second = try Data(contentsOf: copy.appendingPathComponent("sidebar.json"))
        checks["workspaceAndSelectionPersist"] = first == second
            && relaunched.activeSpace.id == space.id && relaunched.selectedTab?.id == pin.id
        let passed = checks.values.allSatisfy { $0 }
        let data = try JSONSerialization.data(withJSONObject: ["passed": passed, "checks": checks], options: [.prettyPrinted, .sortedKeys])
        try data.write(to: result, options: .atomic)
        return passed
    }
}
