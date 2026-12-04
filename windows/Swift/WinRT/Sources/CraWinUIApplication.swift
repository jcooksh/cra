import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI
import WebView2Core

private func recordSmokePhase(_ destination: URL?, _ phase: String) {
    guard let destination,
          let data = try? JSONSerialization.data(withJSONObject: ["passed": false, "phase": phase]) else { return }
    try? data.write(to: destination, options: .atomic)
}

/// Windows presentation over the same sidebar document and mutation rules used by the Mac app.
@main
public final class CraWinUIApplication: SwiftApplication {
    private var browser: CraWinUIWindow?

    public required init() {
        super.init()
    }

    public override func onLaunched(_ args: WinUI.LaunchActivatedEventArgs) {
        let arguments = CommandLine.arguments
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSHomeDirectory(),
                       isDirectory: true)
        let directory = Self.argument("--data-root", from: arguments)
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? base.appendingPathComponent("Cra/Data")
        if let result = Self.argument("--model-smoke", from: arguments) {
            let fixture = Self.argument("--model-fixture", from: arguments).map { URL(fileURLWithPath: $0) }
            let preview = Self.argument("--windows-preview-fixture", from: arguments).map { URL(fileURLWithPath: $0) }
            _ = try? DesktopModelSmoke.run(result: URL(fileURLWithPath: result), fixture: fixture, windowsPreviewFixture: preview)
            clearAndExit()
            return
        }

        let smokeOutput = Self.argument("--smoke", from: arguments).map { URL(fileURLWithPath: $0) }
        recordSmokePhase(smokeOutput, "WinUI launch received")
        do {
            let shell = try CraWinUIWindow(directory: directory)
            browser = shell
            shell.prepareSmoke(output: smokeOutput)
            try shell.show()
            if arguments.contains("--full-screen") { shell.toggleFullScreen() }
            if smokeOutput != nil, let address = Self.argument("--smoke-url", from: arguments) {
                shell.startSmoke(url: address)
            } else {
                shell.startUpdates()
                if let address = Self.argument("--open-url", from: arguments) {
                    shell.openInitialAddress(address)
                }
            }
        } catch {
            if let result = Self.argument("--smoke", from: arguments),
               let data = try? JSONSerialization.data(withJSONObject: ["passed": false, "error": error.localizedDescription]) {
                try? data.write(to: URL(fileURLWithPath: result), options: .atomic)
                clearAndExit()
                return
            }
            let window = Window()
            window.title = "Cra"
            let failure = TextBlock()
            failure.text = error.localizedDescription
            window.content = failure
            try? window.activate()
        }
    }

    public override func onShutdown() {
        browser?.save()
        #if canImport(CraUpdateHost)
        CraWindowsUpdates.applyPendingOnExit()
        #endif
    }

    private func clearAndExit() { try? exit() }

    private static func argument(_ flag: String, from args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
}

private final class CraWinUIWindow {
    private let window = Window()
    private let workspace: DesktopSidebar
    private let directory: URL
    private let privateBrowsing: Bool
    private let root: Grid
    private let tabRail: StackPanel
    private let favorites: StackPanel
    private let spaces: StackPanel
    private let host: Grid
    private let address: TextBox
    private let commandBar: Border
    private let commandRows: StackPanel
    private let addressLabel: Button
    private let status: TextBlock
    private let sidebar: ColumnDefinition
    private let spaceTitle: TextBlock
    private let chrome: Border
    private let dispatcher: WinAppSDK.DispatcherQueue
    private var views: [UUID: WebView2] = [:]
    private var readyViews: Set<UUID> = []
    private var requestedAddresses: [UUID: String] = [:]
    private var initializingViews: [UUID: AnyIAsyncAction] = [:]
    private var environment: CoreWebView2Environment?
    private var environmentInitialization: AnyIAsyncOperation<CoreWebView2Environment?>?
    private var waitingForEnvironment: [(CoreWebView2Environment) -> Void] = []
    private var editingTab: UUID?
    private var commandSuggestions: DesktopCommandBar?
    private var suggestions: [DesktopCommandBar.Row] = []
    private var highlightedSuggestion = 0
    private var sidebarVisible = true
    private var windowActive = false
    private lazy var permissions = CraPermissionAdapter(root: root, dispatcher: dispatcher) { [weak self] id in
        guard let self else { return false }
        return self.windowActive && self.workspace.selectedTab?.id == id
    }
    private var collapsedFolders: Set<UUID> = []
    private var boosts: [Boost] = []
    private var history: [String: HistoryEntry] = [:]
    private var historyDirty = false
    private var archiveDefault = AutoArchive.defaultChoice
    private var archiveProfiles: [String: String] = [:]
    private var archiveTimer: WinAppSDK.DispatcherQueueTimer?
    private var visibleTheme: SpaceTheme?
    private var rowInk = RGB.white
    private var privateWindows: [CraWinUIWindow] = []
    private var closedAction: (() -> Void)?
    private var smokeResult: URL?
    private var smokeAddress: String?
    private var smokeDOMCheck: AnyIAsyncOperation<String>?

    init(directory: URL, privateBrowsing: Bool = false) throws {
        self.directory = directory
        self.privateBrowsing = privateBrowsing
        if privateBrowsing {
            var model = SidebarDocument.fresh()
            model.spaces[0].title = "Private"
            model.spaces[0].theme = .incognito
            workspace = DesktopSidebar(document: model)
        } else {
            workspace = try DesktopSidebar(directory: directory)
        }
        guard let root = try XamlReader.load(Self.layout) as? Grid,
              let tabRail = try root.findName("TabRail") as? StackPanel,
              let favorites = try root.findName("FavoriteTiles") as? StackPanel,
              let spaces = try root.findName("Spaces") as? StackPanel,
              let host = try root.findName("PageHost") as? Grid,
              let address = try root.findName("Address") as? TextBox,
              let commandBar = try root.findName("CommandBar") as? Border,
              let commandRows = try root.findName("CommandRows") as? StackPanel,
              let addressLabel = try root.findName("AddressLabel") as? Button,
              let status = try root.findName("BrowserStatus") as? TextBlock,
              let spaceTitle = try root.findName("SpaceTitle") as? TextBlock,
              let chrome = try root.findName("Chrome") as? Border,
              let sidebar = root.columnDefinitions.getAt(0),
              let dispatcher = window.dispatcherQueue else {
            throw CocoaError(.coderInvalidValue)
        }
        self.root = root
        self.tabRail = tabRail
        self.favorites = favorites
        self.spaces = spaces
        self.host = host
        self.address = address
        self.commandBar = commandBar
        self.commandRows = commandRows
        self.addressLabel = addressLabel
        self.status = status
        self.sidebar = sidebar
        self.spaceTitle = spaceTitle
        self.chrome = chrome
        self.dispatcher = dispatcher
        workspace.hasPage = { [weak self] id in self?.views[id] != nil }
        if !privateBrowsing {
            let source = directory.appendingPathComponent("boosts.json")
            if let data = try? Data(contentsOf: source) {
                boosts = (try? JSONDecoder().decode([Boost].self, from: data)) ?? []
            }
            if let data = try? Data(contentsOf: directory.appendingPathComponent("history.json")) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                if let entries = try? decoder.decode([HistoryEntry].self, from: data) {
                    history = HistoryEntry.index(entries)
                }
            }
            if let data = try? Data(contentsOf: directory.appendingPathComponent("windows-auto-archive.json")),
               let settings = try? JSONDecoder().decode(ArchiveSettings.self, from: data) {
                archiveDefault = AutoArchiveChoice(stored: settings.defaultChoice)
                archiveProfiles = settings.profiles
            }
        }
    }

    func show() throws {
        window.title = privateBrowsing ? "Cra — Private" : "Cra"
        commandBar.visibility = .collapsed
        hook("SidebarButton") { [weak self] in self?.toggleSidebar() }
        hook("Back") { [weak self] in if let web = self?.activeView, web.canGoBack { try? web.goBack() } }
        hook("Forward") { [weak self] in if let web = self?.activeView, web.canGoForward { try? web.goForward() } }
        hook("Reload") { [weak self] in try? self?.activeView?.reload() }
        hook("NewTab") { [weak self] in self?.showAddress(edit: false) }
        hook("Split") { [weak self] in self?.toggleSplit() }
        hook("PrivateWindow") { [weak self] in self?.openPrivateWindow() }
        hook("Boost") { [weak self] in self?.editBoost() }
        hook("NewSpace") { [weak self] in self?.promptForSpace() }
        hook("AddressLabel") { [weak self] in self?.showAddress(edit: true) }
        hook("Go") { [weak self] in self?.submitAddress() }
        hook("CloseCommandBar") { [weak self] in self?.hideAddress() }
        address.textChanged.addHandler { [weak self] _, _ in self?.updateSuggestions() }
        address.keyDown.addHandler { [weak self] _, args in
            guard let args else { return }
            switch args.key {
            case .enter: self?.submitAddress(); args.handled = true
            case .escape: self?.hideAddress(); args.handled = true
            case .up: self?.stepSuggestion(-1); args.handled = true
            case .down: self?.stepSuggestion(1); args.handled = true
            default: break
            }
        }
        window.activated.addHandler { [weak self] _, args in
            guard let self, let args else { return }
            self.windowActive = args.windowActivationState != .deactivated
            self.permissions.cancelInactiveRequest()
        }
        window.closed.addHandler { [weak self] _, _ in
            self?.windowActive = false
            self?.permissions.cancelAll()
            try? self?.archiveTimer?.stop()
            self?.save()
            self?.closedAction?()
        }
        if !privateBrowsing { installMenu() }
        installAccelerators()
        window.content = root
        recordSmokePhase(smokeResult, "WinUI content attached")
        showSelected()
        recordSmokePhase(smokeResult, "Sidebar displayed")
        try window.activate()
        recordSmokePhase(smokeResult, "WinUI window activated")
        if !privateBrowsing { startAutoArchive() }
    }

    func prepareSmoke(output: URL?) {
        smokeResult = output
        recordSmokePhase(smokeResult, "WinUI layout loaded")
    }

    func startSmoke(url: String) {
        smokeAddress = url
        showAddress(edit: false)
        recordSmokePhase(smokeResult, "Command bar opened")
        address.text = url
        updateSuggestions()
        guard suggestions.first?.action == .navigate(url) else {
            showError("The command bar did not recognize the test address.")
            return
        }
        submitAddress()
    }

    func startUpdates() {
        #if canImport(CraUpdateHost)
        CraWindowsUpdates.start { [weak self] message in
            self?.onUI { [weak self] in self?.notice(message) }
        }
        #endif
    }

    func toggleFullScreen() {
        guard let presenter = window.appWindow else { return }
        let isFullScreen = presenter.presenter?.kind == .fullScreen
        try? presenter.setPresenter(isFullScreen ? .overlapped : .fullScreen)
    }

    func openInitialAddress(_ address: String) {
        guard let scheme = URL(string: address)?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
        open(address)
    }

    private func installMenu() {
        guard let button = try? root.findName("CraMenu") as? Button else { return }
        let menu = MenuFlyout()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = MenuFlyoutItem()
            item.text = title
            item.click.addHandler { _, _ in action() }
            menu.items.append(item)
        }
        add("Downloads") { [weak self] in try? self?.activeView?.coreWebView2?.openDefaultDownloadDialog() }
        add("History and Archive") { [weak self] in self?.showHistory() }
        add("Restore Closed Tab") { [weak self] in self?.restoreTab() }
        add("New Folder…") { [weak self] in self?.promptForFolder() }
        add("Import Bookmarks…") { [weak self] in self?.importFile(arc: false) }
        add("Import Arc Sidebar…") { [weak self] in self?.importFile(arc: true) }
        add("New Profile…") { [weak self] in self?.promptForProfile() }
        add("Auto Archive…") { [weak self] in self?.editAutoArchive() }
        #if canImport(CraUpdateHost)
        add("Check for Updates…") { CraWindowsUpdates.check() }
        #endif
        button.flyout = menu
        button.visibility = .visible
    }

    private func importFile(arc: Bool) {
        let title = arc ? "Open the Arc sidebar file" : "Open exported bookmarks"
        let label = arc ? "Arc sidebar JSON" : "Bookmarks HTML"
        guard let url = CraFilePicker.open(title: title, label: label, pattern: arc ? "*.json" : "*.html;*.htm") else { return }
        do {
            let details = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard details.isRegularFile == true, let size = details.fileSize, size <= 64 * 1024 * 1024 else {
                notice("Choose an export file under 64 MB.")
                return
            }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let count = try arc ? workspace.importArc(sidebar: data) : workspace.importBookmarksHTML(data)
            showSelected()
            notice(count == 1 ? "Imported 1 tab." : "Imported \(count) tabs.")
        } catch { notice(error.localizedDescription) }
    }

    private func notice(_ message: String) {
        guard let label = try? root.findName("UpdateStatus") as? TextBlock else { return }
        label.text = message
        label.foreground = brush(rowInk)
        label.visibility = .visible
    }

    func save() {
        guard !privateBrowsing else { return }
        do {
            try workspace.save(to: directory)
            if historyDirty {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(history.values.sorted { $0.lastVisit > $1.lastVisit })
                try data.write(to: directory.appendingPathComponent("history.json"), options: .atomic)
                historyDirty = false
            }
        }
        catch { status.text = "Could not save sidebar data. " + error.localizedDescription }
    }

    private var activeView: WebView2? { workspace.selectedTab.flatMap { views[$0.id] } }

    private func hook(_ name: String, _ action: @escaping () -> Void) {
        guard let button = try? root.findName(name) as? Button else { return }
        button.click.addHandler { _, _ in action() }
    }

    private func installAccelerators() {
        let controlShift = UWP.VirtualKeyModifiers(rawValue: UWP.VirtualKeyModifiers.control.rawValue |
                                                   UWP.VirtualKeyModifiers.shift.rawValue)
        accelerate(.t) { [weak self] in self?.showAddress(edit: false) }
        accelerate(.l) { [weak self] in self?.showAddress(edit: true) }
        accelerate(.w) { [weak self] in
            if let self, let tab = self.workspace.selectedTab { self.closeTab(tab.id) }
        }
        accelerate(.t, controlShift) { [weak self] in self?.restoreTab() }
        accelerate(.n, controlShift) { [weak self] in self?.openPrivateWindow() }
        accelerate(.d) { [weak self] in
            if let self, let tab = self.workspace.selectedTab {
                self.workspace.setPinned(tab.id, !self.workspace.isPinned(tab.id))
                self.showSelected()
            }
        }
        accelerate(.s) { [weak self] in self?.toggleSidebar() }
        accelerate(.y) { [weak self] in self?.showHistory() }
        accelerate(.r) { [weak self] in try? self?.activeView?.reload() }
        accelerate(.j) { [weak self] in try? self?.activeView?.coreWebView2?.openDefaultDownloadDialog() }
        accelerate(.f11, .none) { [weak self] in self?.toggleFullScreen() }
        accelerate(.f12, .none) { [weak self] in try? self?.activeView?.coreWebView2?.openDevToolsWindow() }
        let digits: [UWP.VirtualKey] = [.number1, .number2, .number3, .number4, .number5, .number6, .number7, .number8, .number9]
        for (index, key) in digits.enumerated() {
            accelerate(key) { [weak self] in
                if let self {
                    let tabs = self.workspace.tabs(in: self.workspace.activeSpace.id)
                    if tabs.indices.contains(index) {
                        self.workspace.selectTab(tabs[index].id)
                        self.showSelected()
                    }
                }
            }
            accelerate(key, controlShift) { [weak self] in
                if let self {
                    let spaces = self.workspace.orderedSpaces
                    if spaces.indices.contains(index) {
                        self.workspace.selectSpace(spaces[index].id)
                        self.showSelected()
                    }
                }
            }
        }
    }

    private func accelerate(_ key: UWP.VirtualKey, _ modifiers: UWP.VirtualKeyModifiers = .control,
                            action: @escaping () -> Void) {
        let command = KeyboardAccelerator()
        command.key = key
        command.modifiers = modifiers
        command.invoked.addHandler { _, args in
            args?.handled = true
            action()
        }
        root.keyboardAccelerators.append(command)
    }

    private func restoreTab() {
        if workspace.restoreLast() != nil { showSelected() }
    }

    private func showHistory() {
        guard !privateBrowsing else { return }
        let items = StackPanel()
        items.spacing = 4
        let scroll = ScrollViewer()
        scroll.content = items
        scroll.maxHeight = 430
        let dialog = ContentDialog()
        dialog.title = "History and Archive"
        dialog.content = scroll
        dialog.xamlRoot = root.xamlRoot
        dialog.closeButtonText = "Done"
        let profile = workspace.activeSpace.profileID
        let spaces = Dictionary(workspace.orderedSpaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let archive = workspace.archive.filter {
            CommandBarProfileScope.suggests($0, spaceProfile: { spaces[$0]?.profileID }, on: profile)
        }
        let visits = history.values.filter { CommandBarProfileScope.suggests($0, on: profile) }
            .sorted { $0.lastVisit > $1.lastVisit }
        func row(_ title: String, action: DesktopCommandBar.Action) {
            let button = Button()
            let text = TextBlock()
            text.text = title
            text.textTrimming = .characterEllipsis
            button.content = text
            button.horizontalContentAlignment = .left
            button.horizontalAlignment = .stretch
            button.click.addHandler { [weak self, weak dialog] _, _ in
                try? dialog?.hide()
                self?.execute(action)
            }
            items.children.append(button)
        }
        for entry in archive.prefix(32) { row("Archived · " + entry.item.displayTitle, action: .restoreArchive(entry.id)) }
        for visit in visits.prefix(64) { row(visit.title.isEmpty ? visit.url : visit.title, action: .navigate(visit.url)) }
        if archive.isEmpty && visits.isEmpty {
            let text = TextBlock()
            text.text = "No history in this profile yet."
            items.children.append(text)
        }
        _ = try? dialog.showAsync()
    }

    private func closeTab(_ id: UUID) {
        removeView(id)
        workspace.closeTab(id)
        showSelected()
    }

    private func removeView(_ id: UUID) {
        permissions.cancel(tabID: id)
        if let view = views.removeValue(forKey: id) {
            var index: UInt32 = 0
            if host.children.indexOf(view, &index) { host.children.removeAt(index) }
            try? view.close()
        }
        readyViews.remove(id)
        requestedAddresses.removeValue(forKey: id)
        initializingViews.removeValue(forKey: id)
    }

    private func promptForFolder() {
        nameDialog("New Folder", placeholder: "Folder name") { [weak self] name in
            _ = self?.workspace.makeFolder(title: name)
            self?.showSelected()
        }
    }

    private func promptForSpace() {
        let profiles = workspace.document.profiles ?? []
        let picker = ComboBox()
        picker.header = "Profile"
        picker.items.append("Default")
        for profile in profiles { picker.items.append(profile.name) }
        picker.selectedIndex = 0
        nameDialog("New Space", placeholder: "Space name", accessory: picker) { [weak self] name in
            guard let self else { return }
            let index = Int(picker.selectedIndex) - 1
            let profile = profiles.indices.contains(index) ? profiles[index].id : nil
            _ = self.workspace.makeSpace(title: name, emoji: "", theme: nil, profileID: profile)
            self.showSelected()
        }
    }

    private func promptForProfile() {
        nameDialog("New Profile", placeholder: "Profile name") { [weak self] name in
            _ = self?.workspace.addProfile(name: name)
            self?.save()
        }
    }

    private func nameDialog(_ title: String, placeholder: String, accessory: UIElement? = nil,
                            apply: @escaping (String) -> Void) {
        let input = TextBox()
        input.placeholderText = placeholder
        input.maxLength = 80
        let fields = StackPanel()
        fields.spacing = 8
        fields.children.append(input)
        if let accessory { fields.children.append(accessory) }
        let dialog = ContentDialog()
        dialog.title = title
        dialog.content = fields
        dialog.xamlRoot = root.xamlRoot
        dialog.primaryButtonText = "Create"
        dialog.closeButtonText = "Cancel"
        dialog.primaryButtonClick.addHandler { _, args in
            let name = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { args?.cancel = true }
            else { apply(name) }
        }
        _ = try? dialog.showAsync()
    }

    private struct ArchiveSettings: Codable {
        let defaultChoice: String
        let profiles: [String: String]
    }

    private func startAutoArchive() {
        archiveIdleTabs()
        guard let timer = try? dispatcher.createTimer() else { return }
        timer.interval = WindowsFoundation.TimeSpan(duration: Int64(AutoArchive.passInterval * 10_000_000))
        timer.isRepeating = true
        timer.tick.addHandler { [weak self] _, _ in self?.archiveIdleTabs() }
        archiveTimer = timer
        try? timer.start()
    }

    private func archiveIdleTabs() {
        let activePanes = Set(workspace.selectedSplit?.children ?? [])
        let archived = workspace.autoArchive(preserving: activePanes) { [self] profile in
            AutoArchive.choice(profileID: profile, defaultChoice: archiveDefault, stored: archiveProfiles)
        }
        guard !archived.isEmpty else { return }
        for id in archived { removeView(id) }
        showSelected()
        notice(AutoArchiveNotice.text(count: archived.count))
    }

    private func editAutoArchive() {
        let profile = workspace.activeSpace.profileID
        let profiles = workspace.document.profiles ?? []
        let choices = AutoArchiveThreshold.allCases.map(AutoArchiveChoice.after) + [.never]
        let current = AutoArchive.choice(profileID: profile, defaultChoice: archiveDefault, stored: archiveProfiles)
        let picker = ComboBox()
        picker.header = "Archive tabs after"
        for threshold in AutoArchiveThreshold.allCases { picker.items.append(threshold.label) }
        picker.items.append("Never")
        picker.selectedIndex = Int32(choices.firstIndex(of: current) ?? 0)
        let dialog = ContentDialog()
        dialog.title = profiles.first { $0.id == profile }?.name ?? "Default Profile"
        dialog.content = picker
        dialog.xamlRoot = root.xamlRoot
        dialog.primaryButtonText = "Save"
        dialog.closeButtonText = "Cancel"
        dialog.primaryButtonClick.addHandler { [weak self] _, _ in
            guard let self, choices.indices.contains(Int(picker.selectedIndex)) else { return }
            AutoArchive.setChoice(choices[Int(picker.selectedIndex)], profileID: profile, otherProfiles: profiles.map(\.id),
                                  defaultChoice: &self.archiveDefault, stored: &self.archiveProfiles)
            do {
                let settings = ArchiveSettings(defaultChoice: self.archiveDefault.stored, profiles: self.archiveProfiles)
                let data = try JSONEncoder().encode(settings)
                try data.write(to: self.directory.appendingPathComponent("windows-auto-archive.json"), options: .atomic)
            } catch { self.notice(error.localizedDescription) }
        }
        _ = try? dialog.showAsync()
    }

    private func toggleSidebar() {
        sidebarVisible.toggle()
        sidebar.width = .init(value: sidebarVisible ? 238 : 0, gridUnitType: .pixel)
    }

    private func showAddress(edit: Bool) {
        editingTab = edit ? workspace.selectedTab?.id : nil
        commandSuggestions = DesktopCommandBar(workspace: workspace, privateBrowsing: privateBrowsing,
                                                history: Array(history.values))
        address.text = edit ? workspace.selectedTab?.tab?.url ?? "" : ""
        updateSuggestions()
        commandBar.visibility = .visible
        _ = try? address.focus(.programmatic)
        try? address.selectAll()
    }

    private func hideAddress() {
        commandBar.visibility = .collapsed
        editingTab = nil
        commandSuggestions = nil
        suggestions.removeAll()
        commandRows.children.clear()
    }

    private func submitAddress() {
        guard suggestions.indices.contains(highlightedSuggestion) else { hideAddress(); return }
        execute(suggestions[highlightedSuggestion].action)
    }

    private func updateSuggestions() {
        suggestions = Array((commandSuggestions?.suggestions(for: address.text).rows ?? [])
            .prefix(CommandBarRowWindow.visibleRows))
        highlightedSuggestion = 0
        renderSuggestions()
    }

    private func stepSuggestion(_ offset: Int) {
        guard !suggestions.isEmpty else { return }
        highlightedSuggestion = (highlightedSuggestion + offset + suggestions.count) % suggestions.count
        renderSuggestions()
    }

    private func renderSuggestions() {
        commandRows.children.clear()
        for (index, row) in suggestions.enumerated() {
            let button = Button()
            let label = StackPanel()
            let title = TextBlock()
            let detail = TextBlock()
            title.text = row.title
            title.textTrimming = .characterEllipsis
            detail.text = row.subtitle
            detail.textTrimming = .characterEllipsis
            detail.fontSize = 12
            detail.opacity = 0.65
            label.children.append(title)
            label.children.append(detail)
            button.content = label
            button.horizontalAlignment = .stretch
            button.horizontalContentAlignment = .stretch
            button.background = SolidColorBrush(index == highlightedSuggestion ?
                UWP.Color(a: 255, r: 232, g: 228, b: 247) : UWP.Color())
            button.click.addHandler { [weak self] _, _ in self?.execute(row.action) }
            commandRows.children.append(button)
        }
    }

    private func execute(_ action: DesktopCommandBar.Action) {
        let target = editingTab
        hideAddress()
        switch action {
        case .navigate(let url), .search(let url):
            if let target, let item = workspace.item(target), let view = views[target],
               !workspace.isPinned(target) || !PinnedNavigation.typedURLOpensNewTab(url, from: item.tab?.savedURL ?? "") {
                navigate(view, id: target, to: url)
            } else {
                open(url)
            }
        case .selectTab(let id): workspace.selectTab(id); showSelected()
        case .selectSpace(let id): workspace.selectSpace(id); showSelected()
        case .restoreArchive(let id): _ = workspace.restoreArchived(id); showSelected()
        }
    }

    private func open(_ address: String) {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https", "file", "about"].contains(scheme) else { return }
        workspace.openTab(url: url.absoluteString)
        showSelected()
    }

    private func navigate(_ view: WebView2, id: UUID, to address: String) {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https", "file", "about"].contains(scheme) else { return }
        guard readyViews.contains(id) else { requestedAddresses[id] = address; return }
        view.source = WindowsFoundation.Uri(address)
    }

    private func editBoost() {
        guard !privateBrowsing, let view = activeView, let address = workspace.selectedTab?.tab?.url,
              let site = URL(string: address), let host = site.host,
              ["https", "http"].contains(site.scheme?.lowercased() ?? "") else { return }
        let key = Boost.siteHost(host)
        let existing = boosts.first { $0.host == key }
        let panel = StackPanel()
        panel.spacing = 9
        let website = TextBlock()
        website.text = host
        let name = TextBox()
        name.header = "Name"
        name.text = existing?.name ?? host
        let css = TextBox()
        css.header = "Custom CSS"
        css.acceptsReturn = true
        css.text = existing?.css ?? ""
        css.minHeight = 120
        panel.children.append(website)
        panel.children.append(name)
        panel.children.append(css)
        let dialog = ContentDialog()
        dialog.title = "Site Boost"
        dialog.content = panel
        dialog.xamlRoot = root.xamlRoot
        dialog.primaryButtonText = "Apply"
        dialog.secondaryButtonText = "Turn off"
        dialog.closeButtonText = "Cancel"
        dialog.primaryButtonClick.addHandler { [weak self, weak view] _, _ in
            guard let self, let view, css.text.utf8.count <= 20_000 else { return }
            var boost = existing ?? Boost(host: key, name: host)
            boost.name = String(name.text.prefix(60))
            boost.css = css.text
            boost.enabled = true
            self.storeBoost(boost)
            self.applyBoost(to: view, address: address)
        }
        dialog.secondaryButtonClick.addHandler { [weak self, weak view] _, _ in
            guard let self, let view, var boost = existing else { return }
            boost.enabled = false
            self.storeBoost(boost)
            self.applyBoost(to: view, address: address)
        }
        _ = try? dialog.showAsync()
    }

    private func storeBoost(_ boost: Boost) {
        if let index = boosts.firstIndex(where: { $0.id == boost.id }) { boosts[index] = boost }
        else { boosts.append(boost) }
        do {
            let data = try JSONEncoder().encode(boosts)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("boosts.json"), options: .atomic)
        } catch { showError(error) }
    }

    private func applyBoost(to view: WebView2, address: String) {
        guard !privateBrowsing, let core = view.coreWebView2,
              let url = URL(string: address), let scheme = url.scheme?.lowercased(), let host = url.host,
              ["http", "https"].contains(scheme) else { return }
        let key = Boost.siteHost(host)
        guard !boosts.isEmpty else { return }
        let style = boosts.filter { $0.enabled && $0.host == key }.map(\.stylesheet).joined(separator: "\n")
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        if let port = url.port, (scheme == "https" && port != 443 || scheme == "http" && port != 80) { origin.port = port }
        guard let target = origin.string,
              let json = try? JSONEncoder().encode([target, style]) else { return }
        let values = String(decoding: json, as: UTF8.self)
        let script = """
        (([origin, css]) => {
            if (location.origin !== origin) return;
            let style = document.getElementById('cra-site-boost');
            if (!css) { style?.remove(); return; }
            if (!style) {
                style = document.createElement('style');
                style.id = 'cra-site-boost';
                (document.head || document.documentElement).appendChild(style);
            }
            style.textContent = css;
        })(\(values));
        """
        _ = try? core.executeScriptAsync(script)
    }

    private func showSelected() {
        permissions.cancelInactiveRequest()
        let selected = workspace.selectedTab
        let split = workspace.selectedSplit
        let displayed = split?.children ?? selected.map { [$0.id] } ?? []
        let vertical = split?.split?.orientation == .vertical
        host.columnDefinitions.clear()
        host.rowDefinitions.clear()
        for index in displayed.indices {
            if vertical {
                let lane = RowDefinition()
                lane.height = .init(value: 1, gridUnitType: .star)
                host.rowDefinitions.append(lane)
            } else {
                let lane = ColumnDefinition()
                lane.width = .init(value: 1, gridUnitType: .star)
                host.columnDefinitions.append(lane)
            }
            if let item = workspace.item(displayed[index]), let browser = prepareView(item) {
                try? Grid.setColumn(browser, vertical ? 0 : Int32(index))
                try? Grid.setRow(browser, vertical ? Int32(index) : 0)
            }
        }
        for (id, view) in views { view.visibility = displayed.contains(id) ? .visible : .collapsed }
        status.visibility = selected == nil ? .visible : .collapsed
        addressLabel.content = selected?.tab.flatMap { URL(string: $0.url)?.host } ?? "Search or enter URL"
        refreshSidebar()
        save()
    }

    private func prepareView(_ item: SidebarItem) -> WebView2? {
        if let current = views[item.id] { return current }
        guard let tab = item.tab else { return nil }
        recordSmokePhase(smokeResult, "Creating WebView2 control")
        let view = WebView2()
        let id = item.id
        let profileID = workspace.activeSpace.profileID
        view.navigationCompleted.addHandler { [weak self, weak view] _, args in
            guard let self, let view, let args else { return }
            recordSmokePhase(self.smokeResult, "Navigation completed callback")
            guard args.isSuccess else {
                let failure = args.webErrorStatus
                if failure != .operationCanceled {
                    self.showError("WebView2 navigation failed (\(failure.rawValue)).")
                }
                return
            }
            let url = view.source?.absoluteUri
            recordSmokePhase(self.smokeResult, "WebView2 source received")
            let title = view.coreWebView2?.documentTitle
            recordSmokePhase(self.smokeResult, "Page title received")
            self.workspace.recordNavigation(id, url: url, title: title)
            if let url {
                self.applyBoost(to: view, address: url)
                if !self.privateBrowsing, HistoryEntry.recordVisit(url: url, title: title ?? "", profile: profileID, in: &self.history) {
                    self.historyDirty = true
                }
            }
            if self.workspace.selectedTab?.id == id, let url {
                self.addressLabel.content = URL(string: url)?.host ?? url
            }
            self.refreshSidebar()
            self.save()
            recordSmokePhase(self.smokeResult, "Page state saved")
            self.checkSmokePage(view, url: url, title: title)
        }
        views[id] = view
        host.children.append(view)
        requestedAddresses[id] = tab.url
        let profile = profileID.map { "Cra-" + $0.uuidString.replacingOccurrences(of: "-", with: "").lowercased() } ?? "Default"
        withEnvironment { [weak self, weak view] environment in
            guard let self, let view, self.views[id] != nil else { return }
            recordSmokePhase(self.smokeResult, "WebView2 environment received")
            do {
                guard let options = try environment.createCoreWebView2ControllerOptions() else {
                    throw CocoaError(.featureUnsupported)
                }
                options.profileName = profile
                options.isInPrivateModeEnabled = self.privateBrowsing
                view.coreWebView2Initialized.addHandler { [weak self, weak view] _, args in
                    guard let self, let view, self.views[id] != nil else { return }
                    recordSmokePhase(self.smokeResult, "WebView2 initialized callback")
                    if let args, args.exception < 0 {
                        let code = String(format: "0x%08X", UInt32(bitPattern: args.exception))
                        self.showError("WebView2 could not create this browser profile (\(code)).")
                        return
                    }
                    guard let core = view.coreWebView2 else { return }
                    core.settings?.areHostObjectsAllowed = false
                    core.settings?.isWebMessageEnabled = false
                    self.permissions.attach(to: core, tabID: id)
                    core.newWindowRequested.addHandler { [weak self] _, request in
                        guard let request else { return }
                        request.handled = true
                        if request.isUserInitiated { self?.open(request.uri) }
                    }
                    self.readyViews.insert(id)
                    if let address = self.requestedAddresses.removeValue(forKey: id) {
                        self.navigate(view, id: id, to: address)
                        recordSmokePhase(self.smokeResult, "WebView2 source assigned")
                    }
                }
                guard let action = try view.ensureCoreWebView2Async(environment, options) else {
                    throw CocoaError(.featureUnsupported)
                }
                self.initializingViews[id] = action
                action.completed = { [weak self, weak view] operation, _ in
                    self?.onUI { [weak self, weak view] in
                        guard let self, let view, self.views[id] === view else { return }
                        self.initializingViews.removeValue(forKey: id)
                        do { try operation?.getResults() }
                        catch { self.showError(error) }
                    }
                }
            } catch { self.showError(error) }
        }
        return view
    }

    private func withEnvironment(_ operation: @escaping (CoreWebView2Environment) -> Void) {
        if let environment { operation(environment); return }
        waitingForEnvironment.append(operation)
        guard waitingForEnvironment.count == 1 else { return }

        do {
            recordSmokePhase(smokeResult, "Preparing WebView2 environment")
            let folder = directory.appendingPathComponent("WebView2", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let path = folder.withUnsafeFileSystemRepresentation({ pointer in
                pointer.map { String(cString: $0) }
            }) else { throw CocoaError(.fileWriteInvalidFileName) }
            let activation = try CraWebView2Environment.create(userDataFolder: path)
            environmentInitialization = activation
            recordSmokePhase(smokeResult, "WebView2 environment requested")
            activation.completed = { [weak self] operation, _ in
                self?.onUI { [weak self] in
                    guard let self else { return }
                    self.environmentInitialization = nil
                    let pending = self.waitingForEnvironment
                    self.waitingForEnvironment.removeAll()
                    do {
                        guard let result = try operation?.getResults() else { throw CocoaError(.fileReadUnknown) }
                        self.environment = result
                        for callback in pending { callback(result) }
                    } catch {
                        self.showError(error)
                    }
                }
            }
        } catch {
            waitingForEnvironment.removeAll()
            showError(error)
        }
    }

    private func onUI(_ operation: @escaping () -> Void) {
        _ = try? dispatcher.tryEnqueue(operation)
    }

    private func showError(_ error: any Swift.Error) {
        showError(error.localizedDescription)
    }

    private func showError(_ message: String) {
        status.text = message
        status.visibility = .visible
        if let result = smokeResult,
           let data = try? JSONSerialization.data(withJSONObject: ["passed": false, "error": message]) {
            smokeResult = nil
            try? data.write(to: result, options: .atomic)
            try? window.close()
        }
    }

    private func openPrivateWindow() {
        do {
            let child = try CraWinUIWindow(directory: directory, privateBrowsing: true)
            privateWindows.append(child)
            child.closedAction = { [weak self, weak child] in self?.privateWindows.removeAll { $0 === child } }
            try child.show()
        } catch { showError(error) }
    }

    private func toggleSplit() {
        if let split = workspace.selectedSplit {
            workspace.separateSplit(split.id)
        } else if let first = workspace.selectedTab {
            let other = workspace.tabs(in: workspace.activeSpace.id).last { $0.id != first.id }
                ?? workspace.openTab(url: "about:blank")
            _ = workspace.splitTabs(first.id, other.id)
        }
        showSelected()
    }

    private func refreshSidebar() {
        tabRail.children.clear()
        spaces.children.clear()
        favorites.children.clear()
        let space = workspace.activeSpace
        applyPalette(space.theme)
        spaceTitle.text = (space.emoji.isEmpty ? "" : space.emoji + "  ") + space.title
        let favoriteItems = workspace.children(of: space.favoritesContainerID)
        for start in stride(from: 0, to: favoriteItems.count, by: 4) {
            let row = StackPanel()
            row.orientation = .horizontal
            row.spacing = 5
            for item in favoriteItems[start..<min(start + 4, favoriteItems.count)] {
                let tile = Button()
                tile.content = String(item.displayTitle.prefix(1)).uppercased()
                tile.width = 49
                tile.height = 43
                tile.cornerRadius = CornerRadius(topLeft: 9, topRight: 9, bottomRight: 9, bottomLeft: 9)
                tile.foreground = brush(rowInk)
                tile.background = brush(visibleTheme?.isDark == true ? .white : .black, alpha: 0.08)
                tile.click.addHandler { [weak self] _, _ in
                    self?.workspace.selectTab(item.id)
                    self?.showSelected()
                }
                row.children.append(tile)
            }
            favorites.children.append(row)
        }
        var visited = Set<UUID>()
        let pins = workspace.children(of: space.pinnedContainerID)
        let today = workspace.children(of: space.todayContainerID)
        for item in pins { addRow(item, depth: 0, visited: &visited) }
        if !pins.isEmpty && !today.isEmpty {
            let separator = Border()
            separator.height = 1
            separator.margin = Thickness(left: 8, top: 4, right: 8, bottom: 4)
            separator.background = brush(rowInk, alpha: 0.12)
            tabRail.children.append(separator)
        }
        for item in today { addRow(item, depth: 0, visited: &visited) }
        for item in workspace.orderedSpaces {
            let button = Button()
            button.content = item.emoji.isEmpty ? String(item.title.prefix(1)) : item.emoji
            button.foreground = brush(rowInk)
            button.background = brush(.white, alpha: item.id == space.id ? 0.26 : 0)
            button.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
            button.click.addHandler { [weak self] _, _ in
                self?.workspace.selectSpace(item.id)
                self?.showSelected()
            }
            spaces.children.append(button)
        }
    }

    private func applyPalette(_ theme: SpaceTheme) {
        let resolved = theme.resolved(systemDark: WinUI.Application.current?.requestedTheme == .dark)
        guard visibleTheme != resolved else { return }
        visibleTheme = resolved
        let accent = resolved.accent ?? resolved.colors.first ?? "#DDDDDD"
        rowInk = resolved.isDark ? .white : SpaceTheme.inkRGB(accent)
        spaceTitle.foreground = brush(rowInk, alpha: 0.7)
        let colors = resolved.colors.prefix(6).compactMap { hex -> String? in
            guard let (r, g, b) = HexColor.components(hex) else { return nil }
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()),
                          Int((g * 255).rounded()), Int((b * 255).rounded()))
        }
        if let first = colors.first {
            let stops = colors.count > 1 ? colors : [first, first]
            let markup = stops.enumerated().map { index, color in
                "<GradientStop Color=\"\(color)\" Offset=\"\(Double(index) / Double(stops.count - 1))\"/>"
            }.joined()
            let gradient = "<LinearGradientBrush xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" StartPoint=\"0,0\" EndPoint=\"1,1\">\(markup)</LinearGradientBrush>"
            if let background = try? XamlReader.load(gradient) as? Brush { root.background = background }
        }
        chrome.background = brush(SpaceTheme.toolbarRGB(accent, dark: resolved.isDark))
    }

    private func brush(_ value: RGB, alpha: Double = 1) -> SolidColorBrush {
        func channel(_ number: Double) -> UInt8 { UInt8((max(0, min(1, number)) * 255).rounded()) }
        return SolidColorBrush(UWP.Color(a: channel(alpha), r: channel(value.r), g: channel(value.g), b: channel(value.b)))
    }

    private func addRow(_ item: SidebarItem, depth: Int, visited: inout Set<UUID>) {
        guard depth < 64, visited.insert(item.id).inserted else { return }
        let indent = Double(min(depth * 12, 96))
        let button = Button()
        button.content = (item.isFolder ? collapsedFolders.contains(item.id) ? "▸  " : "▾  " : item.isSplit ? "◫  " : "   ") + item.displayTitle
        button.horizontalAlignment = .stretch
        button.horizontalContentAlignment = .left
        button.margin = Thickness(left: indent, top: 1, right: 0, bottom: 1)
        button.minHeight = 32
        button.foreground = brush(rowInk)
        let selected = workspace.selectedTab?.id == item.id
        button.background = brush(.white, alpha: selected ? (visibleTheme?.isDark == true ? 0.13 : 0.74) : 0)
        button.borderThickness = Thickness(left: 0, top: 0, right: 0, bottom: 0)
        tabRail.children.append(button)
        if item.isTab {
            let menu = MenuFlyout()
            let pin = MenuFlyoutItem()
            pin.text = workspace.isPinned(item.id) ? "Unpin" : "Pin"
            pin.click.addHandler { [weak self] _, _ in
                guard let self else { return }
                self.workspace.setPinned(item.id, !self.workspace.isPinned(item.id))
                self.showSelected()
            }
            menu.items.append(pin)
            let favorite = MenuFlyoutItem()
            favorite.text = workspace.isFavorite(item.id) ? "Remove favorite" : "Add to favorites"
            favorite.click.addHandler { [weak self] _, _ in
                guard let self else { return }
                self.workspace.setFavorite(item.id, !self.workspace.isFavorite(item.id))
                self.showSelected()
            }
            menu.items.append(favorite)
            let close = MenuFlyoutItem()
            close.text = "Close"
            close.click.addHandler { [weak self] _, _ in self?.closeTab(item.id) }
            menu.items.append(close)
            button.contextFlyout = menu
            button.click.addHandler { [weak self] _, _ in
                self?.workspace.selectTab(item.id)
                self?.showSelected()
            }
        } else {
            if item.isFolder {
                button.click.addHandler { [weak self] _, _ in
                    guard let self else { return }
                    if !self.collapsedFolders.insert(item.id).inserted { self.collapsedFolders.remove(item.id) }
                    self.refreshSidebar()
                }
                if collapsedFolders.contains(item.id) { return }
            }
            for child in workspace.children(of: item.id) { addRow(child, depth: depth + 1, visited: &visited) }
        }
    }

    private func checkSmokePage(_ view: WebView2, url: String?, title: String?) {
        guard smokeResult != nil, smokeDOMCheck == nil, let url, url == smokeAddress,
              let title, !title.isEmpty, let core = view.coreWebView2 else { return }
        do {
            recordSmokePhase(smokeResult, "Requesting DOM evidence")
            let script = "({title: document.title, text: document.querySelector('h1')?.textContent || ''})"
            guard let check = try core.executeScriptAsync(script) else { throw CocoaError(.featureUnsupported) }
            smokeDOMCheck = check
            check.completed = { [weak self] operation, _ in
                self?.onUI { [weak self] in
                    guard let self else { return }
                    self.smokeDOMCheck = nil
                    do {
                        let value = try operation?.getResults() ?? ""
                        let dom = try JSONDecoder().decode([String: String].self, from: Data(value.utf8))
                        guard dom["title"] == title else {
                            self.showError("The browser did not return the test page DOM.")
                            return
                        }
                        self.finishSmoke(url: url, title: title, heading: dom["text"] ?? "")
                    } catch { self.showError(error) }
                }
            }
            recordSmokePhase(smokeResult, "Waiting for DOM evidence")
        } catch { showError(error) }
    }

    private func finishSmoke(url: String, title: String, heading: String) {
        guard let result = smokeResult else { return }
        smokeResult = nil
        let details: [String: Any] = ["passed": true, "swift": true, "engine": "WinUI WebView2", "url": url,
                                      "title": title, "heading": heading, "rendered": true]
        if let json = try? JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: result, options: .atomic)
        }
        try? window.close()
    }

    private static let layout = """
    <Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
          xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#242A3C">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="238"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>
      <Grid Grid.Column="0" Padding="10,8,10,7">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
          <StackPanel>
            <StackPanel x:Name="FavoriteTiles" Spacing="5" Margin="1,2,0,7"/>
            <TextBlock x:Name="SpaceTitle" Margin="8,11,0,7" FontWeight="SemiBold" Foreground="#EDF0FA"/>
            <StackPanel x:Name="TabRail" Spacing="3"/>
            <Button x:Name="NewTab" Content="+  New Tab" HorizontalAlignment="Stretch"
                    HorizontalContentAlignment="Left" Background="Transparent" BorderThickness="0"/>
          </StackPanel>
        </ScrollViewer>
        <TextBlock Grid.Row="2" x:Name="UpdateStatus" Foreground="#EDF0FA" TextWrapping="Wrap"
                   Visibility="Collapsed" Margin="4,5,4,4"/>
        <Grid Grid.Row="3" Margin="0,5,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <StackPanel x:Name="Spaces" Orientation="Horizontal" Spacing="3"/>
          <StackPanel Grid.Column="1" Orientation="Horizontal" Spacing="4">
            <Button x:Name="NewSpace" Content="+" AutomationProperties.Name="New space"/>
            <Button x:Name="CraMenu" Content="…" Visibility="Collapsed" AutomationProperties.Name="Cra menu"/>
          </StackPanel>
        </Grid>
      </Grid>
      <Border x:Name="Chrome" Grid.Column="1" Margin="0,7,7,7" CornerRadius="9" Background="#334064" RequestedTheme="Dark">
        <Grid>
          <Grid.RowDefinitions><RowDefinition Height="34"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Grid Grid.Row="0" Padding="6,0,6,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel Orientation="Horizontal" Spacing="2">
              <Button x:Name="SidebarButton" Content="◧" AutomationProperties.Name="Toggle sidebar"/>
              <Button x:Name="Back" Content="←" AutomationProperties.Name="Go back"/>
              <Button x:Name="Forward" Content="→" AutomationProperties.Name="Go forward"/>
              <Button x:Name="Reload" Content="↻" AutomationProperties.Name="Reload"/>
            </StackPanel>
            <Button x:Name="AddressLabel" Grid.Column="1" HorizontalAlignment="Stretch"
                    HorizontalContentAlignment="Center" Background="Transparent" BorderThickness="0"
                    AutomationProperties.Name="Open command bar"/>
            <StackPanel Grid.Column="2" Orientation="Horizontal" Spacing="2">
              <Button x:Name="PrivateWindow" Content="◉" AutomationProperties.Name="New private window"/>
              <Button x:Name="Boost" Content="✧" AutomationProperties.Name="Site Boost"/>
              <Button x:Name="Split" Content="◫" AutomationProperties.Name="Split view"/>
            </StackPanel>
          </Grid>
          <Grid Grid.Row="1" x:Name="PageHost" Background="#F6F4F9">
            <TextBlock x:Name="BrowserStatus" Text="New Tab" Foreground="#766F80" FontSize="22"
                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Grid>
      </Border>
      <Border x:Name="CommandBar" Grid.Column="1" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="10,82,10,0"
              Width="530" CornerRadius="13" Background="#F8F6FC" Padding="12" Canvas.ZIndex="2" RequestedTheme="Light">
        <StackPanel Spacing="6">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <TextBox x:Name="Address" PlaceholderText="Search or Enter URL" FontSize="19"/>
            <Button Grid.Column="1" x:Name="Go" Content="Go" Margin="6,0,4,0"/>
            <Button Grid.Column="2" x:Name="CloseCommandBar" Content="×" AutomationProperties.Name="Close command bar"/>
          </Grid>
          <StackPanel x:Name="CommandRows" Spacing="3"/>
        </StackPanel>
      </Border>
    </Grid>
    """
}
