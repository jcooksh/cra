import Foundation
import WinSDK
import CraWebViewHost

private struct SidebarHit {
    var area: Bounds
    var action: SidebarAction
}

private enum SidebarAction {
    case tab(Foundation.UUID), space(Foundation.UUID), newTab, newSpace, sidebar, minimize, maximize, close, back, forward, reload, address
}

@MainActor
final class BrowserWindow {
    let root: URL
    let state: DesktopSidebar
    private(set) var window: HWND?
    private var addressInput: HWND?
    private var views: [Foundation.UUID: OpaquePointer] = [:]
    private var owners: [OpaquePointer: Foundation.UUID] = [:]
    private var sidebarOpen = true
    private var changingAddress = false
    private var addressEditsExistingTab = false
    private var clicks: [SidebarHit] = []
    private var navigation: [Foundation.UUID: Int32] = [:]
    private var lastFailure: String?
    private var font: HFONT?
    private var mediumFont: HFONT?
    private var titleFont: HFONT?
    private var smokeLocation: URL?
    private var smokeAddress: String?
    private static let sidebarWidth: Int32 = 250
    private static let toolbarHeight: Int32 = 32

    init(root: URL) throws {
        self.root = root
        state = try DesktopSidebar(directory: root)
        state.hasPage = { [weak self] in self?.views[$0] != nil }
        font = WinPainter.font(size: 14)
        mediumFont = WinPainter.font(size: 14, weight: 560)
        titleFont = WinPainter.font(size: 19, weight: 590)
    }

    func attach(to window: HWND) {
        self.window = window
        switchToCurrentTab()
    }

    func attachSmoke(result: URL, url: String) {
        smokeLocation = result
        smokeAddress = url
        open(url: url)
    }

    func process(window: HWND, message: UINT, wParam: WPARAM, lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_PAINT):
            var paint = PAINTSTRUCT()
            if let context = BeginPaint(window, &paint) {
                draw(using: WinPainter(context: context), inside: clientBounds())
                _ = EndPaint(window, &paint)
            }
            return 0
        case UINT(WM_SIZE):
            resizeBrowser()
            arrangeAddressInput()
            redraw()
            return 0
        case UINT(WM_LBUTTONDOWN):
            let raw = UInt(truncatingIfNeeded: lParam)
            let x = Int32(Int16(bitPattern: UInt16(truncatingIfNeeded: raw)))
            let y = Int32(Int16(bitPattern: UInt16(truncatingIfNeeded: raw >> 16)))
            if let hit = clicks.first(where: { $0.area.contains(x: x, y: y) }) { run(hit.action) }
            else if y < 37 {
                _ = ReleaseCapture()
                _ = SendMessageW(window, UINT(WM_NCLBUTTONDOWN), WPARAM(HTCAPTION), 0)
            }
            return 0
        case UINT(WM_APP) + 1:
            _ = handleControlKey(Int32(wParam), shift: lParam != 0)
            return 0
        case UINT(WM_DESTROY):
            persist()
            for view in views.values { CraWebViewDestroy(view) }
            views.removeAll()
            owners.removeAll()
            for handle in [font, mediumFont, titleFont] { if let handle { _ = DeleteObject(handle) } }
            PostQuitMessage(0)
            return 0
        default:
            return nil
        }
    }

    func handleKey(_ message: MSG) -> Bool {
        guard message.message == UINT(WM_KEYDOWN) else { return false }
        let key = Int32(message.wParam)
        if changingAddress && key == 0x0D { submitAddress(); return true }
        if changingAddress && key == 0x1B { closeAddress(); return true }
        guard GetKeyState(0x11) < 0 else { return false }
        return handleControlKey(key, shift: GetKeyState(0x10) < 0)
    }

    private func handleControlKey(_ key: Int32, shift: Bool) -> Bool {
        switch (key, shift) {
        case (0x54, false): showAddress(edit: false)
        case (0x54, true): if state.restoreLast() != nil { switchToCurrentTab() }
        case (0x4C, false): showAddress(edit: true)
        case (0x57, false):
            if let tab = state.selectedTab { close(tab.id) }
        case (0x44, false):
            if let tab = state.selectedTab { state.setPinned(tab.id, !state.isPinned(tab.id)); persist(); redraw() }
        case (0x52, false): if let view = currentView { CraWebViewReload(view) }
        case (0x53, false): run(.sidebar)
        case (0x31...0x39, false):
            let index = Int(key - 0x31)
            let tabs = state.tabs(in: state.activeSpace.id)
            if tabs.indices.contains(index) { state.selectTab(tabs[index].id); switchToCurrentTab() }
        default: return false
        }
        return true
    }

    func receive(view: OpaquePointer?, event: Int32, text: String?, detail: Int32) {
        if event == 2 {
            lastFailure = text ?? "Could not open this page."
            redraw()
        }
        guard let view, let id = owners[view] else { return }
        switch event {
        case 3: if let text { state.recordNavigation(id, url: text, title: nil); persist() }
        case 4: if let text { state.recordNavigation(id, url: nil, title: text); persist(); completeSmoke(for: id) }
        case 5: navigation[id] = detail
        case 6:
            if detail == 0 && smokeLocation != nil { completeSmoke(for: id) }
        case 7: if let text { open(url: text) }
        case 9: close(id)
        case 12: lastFailure = "The browser engine stopped. Reload the tab to try again."
        case 13: if detail == 0 { completeSmoke(for: id) }
        default: break
        }
        redraw()
    }

    private var currentView: OpaquePointer? { state.selectedTab.flatMap { views[$0.id] } }

    private func clientBounds() -> Bounds {
        guard let window else { return Bounds(x: 0, y: 0, width: 1, height: 1) }
        var rect = RECT()
        _ = GetClientRect(window, &rect)
        return Bounds(x: 0, y: 0, width: rect.right, height: rect.bottom)
    }

    private func pageFrame(_ frame: Bounds) -> Bounds {
        let offset = sidebarOpen ? Self.sidebarWidth : 7
        return Bounds(x: offset, y: 7, width: max(0, frame.width - offset - 7), height: max(0, frame.height - 14))
    }

    private func redraw() { if let window { _ = InvalidateRect(window, nil, false) } }

    private func arrangeAddressInput() {
        guard let addressInput, changingAddress else { return }
        let bounds = pageFrame(clientBounds())
        let width = min(540, max(180, bounds.width - 44))
        _ = MoveWindow(addressInput, bounds.x + (bounds.width - width) / 2, 52, width, 38, true)
    }

    private func resizeBrowser() {
        let bounds = pageFrame(clientBounds())
        for view in views.values {
            CraWebViewSetBounds(view, bounds.x, bounds.y + Self.toolbarHeight,
                                bounds.width, max(0, bounds.height - Self.toolbarHeight))
        }
    }

    private func switchToCurrentTab() {
        lastFailure = nil
        if let tab = state.selectedTab, let window, case .tab(let data) = tab.data, views[tab.id] == nil {
            let cache = root.appendingPathComponent("WebView2", isDirectory: true).path
            let profile = state.activeSpace.profileID.map { "Cra-" + $0.uuidString.replacingOccurrences(of: "-", with: "").lowercased() } ?? "Default"
            let view = cache.withWideCString { directory in
                profile.withWideCString { name in
                    CraWebViewCreate(UnsafeMutableRawPointer(window), directory, name, 0, nativeBrowserEvent,
                                     Unmanaged.passUnretained(self).toOpaque())
                }
            }
            if let view {
                register(view, tabID: tab.id)
                data.url.withWideCString { _ = CraWebViewNavigate(view, $0) }
            }
        }
        for (id, view) in views { CraWebViewSetVisible(view, id == state.selectedTab?.id ? 1 : 0) }
        resizeBrowser()
        persist()
        redraw()
    }

    private func register(_ view: OpaquePointer, tabID: Foundation.UUID) {
        views[tabID] = view
        owners[view] = tabID
        CraWebViewSetPopupCallback(view, nativePopup)
        CraWebViewSetAcceleratorCallback(view, nativeAccelerator)
    }

    func popup(url: String, request: OpaquePointer) {
        guard let window, let parsed = URL(string: url),
              ["http", "https", "about"].contains(parsed.scheme?.lowercased() ?? "") else { return }
        let tab = state.openTab(url: url)
        guard let view = CraWebViewCreatePopup(UnsafeMutableRawPointer(window), request, nativeBrowserEvent,
                                              Unmanaged.passUnretained(self).toOpaque()) else {
            state.closeTab(tab.id)
            return
        }
        register(view, tabID: tab.id)
        switchToCurrentTab()
    }

    func accelerator(key: UInt32, modifiers: UInt32) -> Int32 {
        guard let window, modifiers & 2 != 0, modifiers & 4 == 0,
              [0x54, 0x4C, 0x57, 0x44, 0x52, 0x53].contains(key) || (0x31...0x39).contains(key) else { return 0 }
        _ = PostMessageW(window, UINT(WM_APP) + 1, WPARAM(key), modifiers & 1 != 0 ? 1 : 0)
        return 1
    }

    private func persist() {
        do { try state.save(to: root) }
        catch { lastFailure = error.localizedDescription }
    }

    private func open(url: String) {
        guard let parsed = URL(string: url), ["http", "https", "file", "about"].contains(parsed.scheme?.lowercased() ?? "") else { return }
        state.openTab(url: url)
        switchToCurrentTab()
    }

    private func close(_ id: Foundation.UUID) {
        if let view = views.removeValue(forKey: id) { owners.removeValue(forKey: view); CraWebViewDestroy(view) }
        state.closeTab(id)
        switchToCurrentTab()
    }

    private func closeAddress() {
        changingAddress = false
        if let addressInput { _ = ShowWindow(addressInput, SW_HIDE) }
        if let currentView { CraWebViewFocus(currentView) }
        else if let window { _ = SetFocus(window) }
    }

    private func showAddress(edit: Bool) {
        guard let window else { return }
        addressEditsExistingTab = edit
        changingAddress = true
        if addressInput == nil {
            addressInput = "EDIT".withWideCString { className in
                CreateWindowExW(UInt32(WS_EX_CLIENTEDGE), className, nil,
                    UInt32(WS_CHILD) | UInt32(ES_AUTOHSCROLL), 0, 0, 0, 0, window, nil, GetModuleHandleW(nil), nil)
            }
            if let addressInput, let titleFont {
                _ = SendMessageW(addressInput, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: titleFont)), 1)
            }
        }
        guard let addressInput else { return }
        let text: String
        if edit, let tab = state.selectedTab, case .tab(let value) = tab.data { text = value.url }
        else { text = "" }
        text.withWideCString { _ = SetWindowTextW(addressInput, $0) }
        arrangeAddressInput()
        _ = ShowWindow(addressInput, SW_SHOW)
        _ = SetWindowPos(addressInput, nil, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE))
        _ = SetFocus(addressInput)
        _ = SendMessageW(addressInput, UINT(EM_SETSEL), 0, -1)
    }

    private func submitAddress() {
        guard let addressInput else { return }
        let value = readWindowText(addressInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { closeAddress(); return }
        let url = TypedURL.pinnedDestination(value) ?? SearchEngine.google.searchURL(value)
        let existing = addressEditsExistingTab ? state.selectedTab : nil
        closeAddress()
        if let item = existing, let view = views[item.id], case .tab(let data) = item.data,
           !state.isPinned(item.id) || !PinnedNavigation.typedURLOpensNewTab(url, from: data.savedURL) {
            url.withWideCString { _ = CraWebViewNavigate(view, $0) }
        } else {
            open(url: url)
        }
    }

    private func run(_ action: SidebarAction) {
        switch action {
        case let .tab(id): state.selectTab(id); switchToCurrentTab()
        case let .space(id): state.selectSpace(id); switchToCurrentTab()
        case .newTab: showAddress(edit: false)
        case .newSpace: state.makeSpace(title: "Space \(state.orderedSpaces.count + 1)"); switchToCurrentTab()
        case .sidebar: sidebarOpen.toggle(); resizeBrowser(); arrangeAddressInput(); redraw()
        case .minimize: if let window { _ = ShowWindow(window, SW_MINIMIZE) }
        case .maximize: if let window { _ = ShowWindow(window, IsZoomed(window) ? SW_RESTORE : SW_MAXIMIZE) }
        case .close: if let window { _ = DestroyWindow(window) }
        case .back: if let currentView { CraWebViewBack(currentView) }
        case .forward: if let currentView { CraWebViewForward(currentView) }
        case .reload: if let currentView { CraWebViewReload(currentView) }
        case .address: showAddress(edit: true)
        }
    }

    private func completeSmoke(for id: Foundation.UUID) {
        guard let result = smokeLocation, let address = smokeAddress,
              let tab = state.selectedTab, tab.id == id, case .tab(let data) = tab.data,
              data.url == address, !data.savedTitle.isEmpty else { return }
        smokeLocation = nil
        let details: [String: Any] = ["passed": true, "engine": "WebView2", "swift": true,
                                      "url": data.url, "title": data.savedTitle, "space": state.activeSpace.title]
        do {
            let json = try JSONSerialization.data(withJSONObject: details, options: [.prettyPrinted, .sortedKeys])
            try json.write(to: result, options: .atomic)
        } catch {
            lastFailure = error.localizedDescription
        }
        if let window { _ = PostMessageW(window, UINT(WM_CLOSE), 0, 0) }
    }

    private func draw(using paint: WinPainter, inside frame: Bounds) {
        clicks.removeAll(keepingCapacity: true)
        let space = state.activeSpace
        let first = WinColor(hex: space.theme.colors.first ?? "#1C242B")
        let second = WinColor(hex: space.theme.colors.last ?? "#3A3660")
        let ink = WinColor(space.theme.appearance == "light" ? 0x282539 : 0xF4F0FA)
        let subtle = ink.blended(with: first, opacity: 0.30)
        let elevated = first.blended(with: ink, opacity: space.theme.appearance == "light" ? 0.08 : 0.13)
        for y in stride(from: Int32(0), to: frame.height, by: 7) {
            let weight = Double(y) / Double(max(frame.height, 1))
            paint.fill(Bounds(x: 0, y: y, width: frame.width, height: 7), first.blended(with: second, opacity: weight))
        }

        let pane = pageFrame(frame)
        let toolbar = Bounds(x: pane.x, y: pane.y, width: pane.width, height: Self.toolbarHeight)
        paint.rounded(pane, radius: 9, color: elevated)
        paint.rounded(toolbar, radius: 8, color: first.blended(with: second, opacity: 0.58))
        icon("◧", at: toolbar.x + 4, y: toolbar.y, action: .sidebar)
        icon("←", at: toolbar.x + 37, y: toolbar.y, action: .back)
        icon("→", at: toolbar.x + 68, y: toolbar.y, action: .forward)
        icon("↻", at: toolbar.x + 99, y: toolbar.y, action: .reload)
        let displayURL: String
        if let tab = state.selectedTab, case .tab(let content) = tab.data,
           let uri = URL(string: content.url), let host = uri.host { displayURL = host }
        else { displayURL = "Search or enter URL" }
        let address = Bounds(x: toolbar.x + 138, y: toolbar.y, width: max(0, toolbar.width - 177), height: toolbar.height)
        paint.write(displayURL, in: address, color: ink, font: mediumFont, centered: true)
        clicks.append(SidebarHit(area: address, action: .address))
        if currentView == nil {
            let center = Bounds(x: pane.x + 18, y: pane.y + pane.height / 2 - 18, width: max(0, pane.width - 36), height: 36)
            paint.write(lastFailure ?? "New Tab", in: center, color: subtle, font: titleFont, centered: true)
        }
        guard sidebarOpen else { return }

        let controls: [(UInt32, SidebarAction)] = [(0xFF5F57, .close), (0xFEBC2E, .minimize), (0x28C840, .maximize)]
        for (index, item) in controls.enumerated() {
            let x = Int32(14 + index * 20)
            paint.rounded(Bounds(x: x, y: 15, width: 12, height: 12), radius: 6, color: WinColor(item.0), circle: true)
            clicks.append(SidebarHit(area: Bounds(x: x - 3, y: 11, width: 18, height: 20), action: item.1))
        }

        let tabs = state.tabs(in: space.id)
        let favorites = tabs.filter { $0.parentID == space.favoritesContainerID }
        let chipWidth: Int32 = 52
        for (index, favorite) in favorites.prefix(12).enumerated() {
            let x = Int32(index % 4) * 57 + 12
            let y = Int32(index / 4) * 50 + 46
            let tile = Bounds(x: x, y: y, width: chipWidth, height: 44)
            paint.rounded(tile, radius: 10, color: elevated)
            paint.write(String(favorite.displayTitle.prefix(1)).uppercased(), in: tile, color: ink, font: titleFont, centered: true)
            clicks.append(SidebarHit(area: tile, action: .tab(favorite.id)))
        }
        var y = Int32((favorites.prefix(12).count + 3) / 4) * 50 + 49
        paint.write(space.title, in: Bounds(x: 16, y: y, width: 211, height: 29), color: subtle, font: mediumFont)
        y += 31
        var markedToday = false
        for item in tabs where item.parentID != space.favoritesContainerID {
            if item.parentID == space.todayContainerID && !markedToday {
                paint.fill(Bounds(x: 16, y: y + 5, width: 216, height: 1), elevated)
                y += 11
                markedToday = true
            }
            if y + 35 >= frame.height - 74 { break }
            let bounds = Bounds(x: 9, y: y, width: Self.sidebarWidth - 19, height: 34)
            if item.id == state.selectedTab?.id { paint.rounded(bounds, radius: 8, color: elevated) }
            paint.write("◦", in: Bounds(x: 17, y: y, width: 20, height: 34), color: subtle, font: mediumFont, centered: true)
            paint.write(item.displayTitle, in: Bounds(x: 42, y: y, width: Self.sidebarWidth - 57, height: 34), color: ink, font: font)
            clicks.append(SidebarHit(area: bounds, action: .tab(item.id)))
            y += 35
        }
        let new = Bounds(x: 13, y: y, width: 202, height: 32)
        paint.write("+   New Tab", in: new, color: subtle, font: font)
        clicks.append(SidebarHit(area: new, action: .newTab))
        for (index, other) in state.orderedSpaces.prefix(7).enumerated() {
            let spaceChip = Bounds(x: (Int32(index) * 26) + 15, y: frame.height - 38, width: 23, height: 24)
            if other.id == space.id { paint.rounded(spaceChip, radius: 7, color: elevated) }
            let badge = other.emoji.isEmpty ? String(other.title.prefix(1)) : other.emoji
            paint.write(badge, in: spaceChip, color: ink, font: font, centered: true)
            clicks.append(SidebarHit(area: spaceChip, action: .space(other.id)))
        }
        icon("+", at: 214, y: frame.height - 41, action: .newSpace)

        func icon(_ glyph: String, at x: Int32, y: Int32, action: SidebarAction) {
            let bounds = Bounds(x: x, y: y, width: 30, height: 31)
            paint.write(glyph, in: bounds, color: ink, font: font, centered: true)
            clicks.append(SidebarHit(area: bounds, action: action))
        }
    }
}

private func nativeBrowserEvent(_ context: UnsafeMutableRawPointer?, _ view: OpaquePointer?, _ event: Int32,
                                _ message: UnsafePointer<UInt16>?, _ detail: Int32) {
    guard let context else { return }
    let text = message.map { String(decodingCString: $0, as: UTF16.self) }
    MainActor.assumeIsolated {
        Unmanaged<BrowserWindow>.fromOpaque(context).takeUnretainedValue()
            .receive(view: view, event: event, text: text, detail: detail)
    }
}


private func nativePopup(_ context: UnsafeMutableRawPointer?, _ opener: OpaquePointer?, _ address: UnsafePointer<UInt16>?,
                         _ request: OpaquePointer?) {
    guard let context, let address, let request else { return }
    let url = String(decodingCString: address, as: UTF16.self)
    MainActor.assumeIsolated { Unmanaged<BrowserWindow>.fromOpaque(context).takeUnretainedValue().popup(url: url, request: request) }
}

private func nativeAccelerator(_ context: UnsafeMutableRawPointer?, _ view: OpaquePointer?, _ key: UInt32,
                               _ modifiers: UInt32) -> Int32 {
    guard let context else { return 0 }
    return MainActor.assumeIsolated {
        Unmanaged<BrowserWindow>.fromOpaque(context).takeUnretainedValue().accelerator(key: key, modifiers: modifiers)
    }
}
