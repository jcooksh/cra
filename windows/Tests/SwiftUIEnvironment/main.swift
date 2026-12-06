import AppKit
import Dispatch
import Foundation
import MenuInteractionSupport
import Observation
import SwiftUI
import WinSDK

@Observable
private final class Routes {
    struct Options {
        var destination: Foundation.UUID?
    }

    static let littleWindowID = Foundation.UUID()
    var options = Options()
    var entries: [Foundation.UUID] = [Foundation.UUID()]
    var patterns: [Foundation.UUID: String] = [:]
    var includeWork = true
    var menuScope = 1
    var segment = 0
    @ObservationIgnored var reportedScopes: [[Int]] = []
    @ObservationIgnored var reportedWork: [Bool] = []
    @ObservationIgnored var contextActions = 0
    var name: String

    init(_ name: String) { self.name = name }
}

private struct RouteEditor: View {
    @Environment(Routes.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedRoute: Foundation.UUID?
    @FocusState private var focusedName: Bool

    var body: some View {
        @Bindable var store = store
        VStack {
            Text(store.name)
            Text(focusedRoute.map { String($0.uuidString) } ?? (focusedName ? "Name" : "No Focus"))
            ForEach(store.entries, id: \.self) { id in
                AirTrafficControlRouteField(id: id, text: Binding(
                    get: { store.patterns[id, default: ""] },
                    set: { store.patterns[id] = $0 }), focus: $focusedRoute)
            }
            TextField("Name", text: Binding(get: { store.name }, set: { store.name = $0 }))
                .focused($focusedName)
            Button("New Route") {
                let id = Foundation.UUID()
                store.entries.append(id)
                focusedRoute = id
            }
            Picker("Open in", selection: $store.options.destination) {
                Section("Open in Space") {
                    Text("Most Recent Space").tag(Foundation.UUID?.none)
                    ForEach(store.entries.prefix(1), id: \.self) { id in
                        Text("Home").tag(Foundation.UUID?.some(id))
                    }
                }
                Divider()
                Text("Little Window").tag(Foundation.UUID?.some(Routes.littleWindowID))
            }
            .labelsHidden()
            Menu("Profiles") {
                Toggle("Work", isOn: $store.includeWork)
                Button("Unavailable", action: { store.includeWork = true }).disabled(true)
                Divider()
                Picker("Scope", selection: $store.menuScope) {
                    Label("Suggested", systemImage: "star").tag(0)
                    Label("All Symbols", systemImage: "square.grid.2x2").tag(1)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .accessibilityAddTraits(store.includeWork ? .isSelected : [])
            .onChange(of: store.menuScope, initial: true) { old, new in
                store.reportedScopes.append([old, new])
            }
            .onChange(of: store.includeWork) { store.reportedWork.append(store.includeWork) }
            Text("More options")
                .contextMenu {
                    Button("Use this option") { store.contextActions += 1 }
                    Button("Unavailable option") { store.contextActions += 10 }.disabled(true)
                }
            Picker("Mode", selection: $store.segment) {
                Text("Default").tag(0)
                Text("Fast").tag(1)
                Text("Disabled").tag(2).disabled(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            Button("Close") { dismiss() }
        }
        .frame(width: 300, height: 320)
    }
}

@Observable
private final class RouteList {
    var count = 12
}

private struct ScrollableRoutes: View {
    let routes: RouteList

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<routes.count, id: \.self) { number in
                        Text("Route \(number)").frame(height: 24).id(number)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: routes.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
        }
        .frame(width: 300, height: 120)
    }
}

@MainActor
private final class Checks: NSApplicationDelegate {
    private let outer = Routes("Outer preference")
    private let settings = Routes("Active preference")
    private let parent = NSWindow(contentRect: .init(x: 160, y: 160, width: 460, height: 420),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let sheet = NSPanel(contentRect: .init(x: 0, y: 0, width: 360, height: 360),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let scrollRoutes = RouteList()
    private var detached = false
    private var failures = 0
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        sheet.contentViewController = NSHostingController(rootView: RouteEditor().environment(settings).environment(outer))
        parent.makeKeyAndOrderFront(nil)
        parent.beginSheet(sheet) { response in self.detached = response == .stop }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600)) { self.checkInitialMount() }
    }

    private func expect(_ condition: Bool, _ detail: String) {
        if !condition { failures += 1 }
        results.append((condition ? "PASS " : "FAIL ") + detail)
    }

    private func descendants(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { descendants($0) }
    }

    private var fields: [NSTextField] { descendants(sheet.contentView).compactMap { $0 as? NSTextField } }
    private var editors: [NSTextField] { fields.filter(\.isEditable) }

    private func click(_ title: String) {
        descendants(sheet.contentView).compactMap { $0 as? NSButton }.first { $0.title == title }?.performClick(nil)
    }

    private func checkInitialMount() {
        let hwnd = sheet.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        expect(hwnd != nil && GetForegroundWindow() == hwnd &&
               MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONEAREST)) ==
                   MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
               "native settings sheet is foreground on the primary monitor")
        expect(fields.contains { $0.stringValue == settings.name } && !fields.contains { $0.stringValue == outer.name },
               "typed environment resolves the nearest injected observable store")
        expect(editors.first?.placeholderString == "crabrowser.app" && editors.first?.frame.width == 210,
               "the original Air Traffic Control URL field mounts with its prompt and width")
        click("New Route")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180)) { self.checkInsertedRoute() }
    }

    private func checkInsertedRoute() {
        let routeFields = editors.filter { $0.placeholderString == "crabrowser.app" }
        let newID = settings.entries.last
        let hwnd = GetFocus()
        expect(settings.entries.count == 2 && outer.entries.count == 1, "route action mutates the injected store")
        expect(newID != nil && hwnd != nil && routeFields.count == 2 && routeFields.last?.currentEditor() != nil,
               "UUID focus transfers to the newly mounted native URL editor")
        if let hwnd { _ = SendMessageW(hwnd, UINT(WM_CHAR), WPARAM(0x78), 1) }
        expect(newID.flatMap { settings.patterns[$0] } == "x", "native text edits update the injected route binding")
        if let name = editors.last { sheet.makeFirstResponder(name) }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180)) { self.checkNewResponder() }
    }

    private func checkNewResponder() {
        expect(editors.last?.currentEditor() != nil && fields.contains { $0.stringValue == "Name" },
               "native responder changes clear UUID focus and update Boolean focus")
        verifyPicker()
    }

    private func verifyPicker() {
        guard let handle = sheet.nativeWindowHandle,
              let popup = descendants(sheet.contentView).compactMap({ $0 as? NSButton })
                .first(where: { $0.title.hasPrefix("Most Recent Space") }) else {
            expect(false, "the bound popup displays its current destination")
            finish()
            return
        }
        func select(_ row: Int32) -> TestMenuReceipt? {
            selectRow(row, from: popup, in: handle)
        }
        let first = select(2)
        expect(first?.count == 5 && first?.visible == 1 && first?.destroyed == 1,
               "native destination menu owns and destroys five visible rows")
        expect((first?.disabledRows ?? 0) & 1 == 1 && first?.separators == 8 && first?.checkedRows == 2,
               "native destination menu has a disabled section header, a separator and a checked default")
        expect(first?.sentInput == 1 && settings.options.destination == settings.entries.first &&
               outer.options.destination == nil, "native option click writes its tagged UUID via Bindable")
        DispatchQueue.main.async {
            self.expect(popup.title.hasPrefix("Home"), "the same host popup updates to the selected destination")
            let second = select(1)
            self.expect(second?.checkedRows == 4 && second?.sentInput == 1 && self.settings.options.destination == nil,
                        "a real native menu selection restores the nil default destination")
            self.verifyDropdown(handle)
        }
    }

    private func selectRow(_ row: Int32, from popup: NSButton, in handle: UnsafeMutableRawPointer) -> TestMenuReceipt? {
        let anchor = popup.convert(NSPoint(x: popup.bounds.minX, y: popup.bounds.minY), to: nil)
        let scale = sheet.backingScaleFactor
        let x = Int32((anchor.x * scale).rounded())
        let y = Int32(((sheet.frame.height - anchor.y) * scale).rounded())
        guard testMenuBegin(handle, row, -1, x, y) != 0 else { return nil }
        popup.performClick(nil)
        return testMenuEnd(handle)
    }

    private func verifyDropdown(_ handle: UnsafeMutableRawPointer) {
        guard let popup = descendants(sheet.contentView).compactMap({ $0 as? NSButton })
            .first(where: { $0.title == "Profiles" && !$0.isBordered }) else {
            expect(false, "SwiftUI Menu mounts a borderless action with hidden indicator")
            finish()
            return
        }
        func selection() -> Int32 {
            let point = popup.convert(NSPoint(x: popup.bounds.midX, y: popup.bounds.midY), to: nil)
            let scale = sheet.backingScaleFactor
            return testAccessibleSelection(handle, Int32((point.x * scale).rounded()),
                Int32(((sheet.frame.height - point.y) * scale).rounded()))
        }
        expect(selection() == 1, "Windows accessibility exposes the SwiftUI selected trait")
        expect(settings.reportedScopes == [[1, 1]] && settings.reportedWork.isEmpty,
               "initial onChange fires once with the initial pair and default observers wait")
        let first = selectRow(0, from: popup, in: handle)
        expect(first?.count == 5 && first?.checkedRows == 17 && first?.images == 24 &&
               first?.separators == 4 && (first?.disabledRows ?? 0) & 2 == 2 && first?.visible == 1,
               "SwiftUI menu preserves checked and disabled rows, separators and inline Picker icons (\(first.map { "rows=\($0.count) checks=\($0.checkedRows) images=\($0.images) disabled=\($0.disabledRows) separators=\($0.separators) visible=\($0.visible)" } ?? "no menu"))")
        expect(first?.sentInput == 1 && first?.destroyed == 1 && !settings.includeWork,
               "native toggle click writes its SwiftUI binding and closes the popup")
        DispatchQueue.main.async {
            self.expect(selection() == 0, "Windows accessibility observes the selected trait clearing on the same control")
            self.expect(self.settings.reportedWork == [false], "zero-argument onChange fires for the changed menu toggle")
            let second = self.selectRow(3, from: popup, in: handle)
            self.expect(second?.checkedRows == 16 && second?.sentInput == 1 && self.settings.menuScope == 0,
                        "reopened menu observes the toggle change and writes the inline Picker tag")
            DispatchQueue.main.async {
                self.expect(self.settings.reportedScopes == [[1, 1], [1, 0]],
                            "two-argument onChange retains the old value across redraws")
                self.verifyContextMenu(handle)
                self.verifySegments(handle)
            }
        }
    }

    private func verifySegments(_ handle: UnsafeMutableRawPointer) {
        let buttons = descendants(sheet.contentView).compactMap { $0 as? NSButton }
        guard let first = buttons.first(where: { $0.title == "Default" }),
              let fast = buttons.first(where: { $0.title == "Fast" }),
              let disabled = buttons.first(where: { $0.title == "Disabled" }) else {
            expect(false, "mount all original Picker tags as adjacent buttons")
            finish()
            return
        }
        expect(first.isAccessibilitySelected() && !fast.isAccessibilitySelected() && !disabled.isEnabled,
               "segmented Picker exposes its selected and disabled choices")
        let point = fast.convert(NSPoint(x: fast.bounds.midX, y: fast.bounds.midY), to: nil)
        let scale = sheet.backingScaleFactor
        let x = Int32((point.x * scale).rounded())
        let y = Int32(((sheet.frame.height - point.y) * scale).rounded())
        let packed = UInt32(UInt16(truncatingIfNeeded: x)) | UInt32(UInt16(truncatingIfNeeded: y)) << 16
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        _ = SendMessageW(hwnd, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), LPARAM(packed))
        _ = SendMessageW(hwnd, UINT(WM_LBUTTONUP), 0, LPARAM(packed))
        DispatchQueue.main.async {
            self.expect(self.settings.segment == 1 && fast.isAccessibilitySelected() && !first.isAccessibilitySelected(),
                        "a native segment click changes the bound selection and retains its controls")
            self.finish()
        }
    }

    private func verifyContextMenu(_ handle: UnsafeMutableRawPointer) {
        guard let label = fields.first(where: { $0.stringValue == "More options" }) else {
            return expect(false, "mount the SwiftUI context menu anchor")
        }
        let point = label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil)
        let scale = sheet.backingScaleFactor
        let x = Int32((point.x * scale).rounded())
        let y = Int32(((sheet.frame.height - point.y) * scale).rounded())
        guard testMenuBegin(handle, 0, -1, x, y) != 0 else {
            return expect(false, "install the right-click popup probe")
        }
        let packed = UInt32(UInt16(truncatingIfNeeded: x)) | UInt32(UInt16(truncatingIfNeeded: y)) << 16
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        _ = SendMessageW(hwnd, UINT(WM_RBUTTONDOWN), WPARAM(MK_RBUTTON), LPARAM(packed))
        _ = SendMessageW(hwnd, UINT(WM_RBUTTONUP), 0, LPARAM(packed))
        let receipt = testMenuEnd(handle)
        expect(receipt.visible == 1 && receipt.anchorMatches == 1 && receipt.count == 2 &&
               receipt.disabledRows == 2 && receipt.sentInput == 1 && receipt.destroyed == 1 && settings.contextActions == 1,
               "native right-click opens the SwiftUI context menu at the pointer and invokes one enabled action (\(receipt), actions=\(settings.contextActions))")
    }

    private func finish() {
        click("Close")
        expect(detached && parent.attachedSheet == nil && !sheet.isVisible && parent.isVisible,
               "environment dismiss ends only the presented native sheet")
        parent.contentViewController = NSHostingController(rootView: ScrollableRoutes(routes: scrollRoutes))
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { self.verifyScrollReader() }
    }

    private func verifyScrollReader() {
        guard let scroll = descendants(parent.contentView).compactMap({ $0 as? NSScrollView }).first else {
            expect(false, "SwiftUI scroll content is backed by an AppKit clip and native scroller")
            writeReceipt()
            return
        }
        expect(scroll.hasVerticalScroller && scroll.contentView.isFlipped &&
               scroll.documentVisibleRect.minY == 0 && scroll.documentVisibleRect.height == 120,
               "SwiftUI scroll content starts at the top in the original native clip view")
        scrollRoutes.count += 1
        DispatchQueue.main.async {
            let end = scroll.documentVisibleRect
            self.expect(end.minY > 0 && end.maxY == scroll.documentView?.bounds.maxY,
                        "observed route insertion scrolls its SwiftUI identity into the bottom of the native clip")
            if let raw = self.parent.nativeWindowHandle {
                let hwnd = raw.assumingMemoryBound(to: HWND__.self)
                let rect = scroll.convert(scroll.bounds, to: nil)
                let scale = self.parent.backingScaleFactor
                var point = POINT(x: Int32((rect.midX * scale).rounded()),
                                  y: Int32(((self.parent.frame.height - rect.midY) * scale).rounded()))
                if ClientToScreen(hwnd, &point) {
                    let position = UInt32(UInt16(truncatingIfNeeded: point.x)) | UInt32(UInt16(truncatingIfNeeded: point.y)) << 16
                    _ = SendMessageW(hwnd, UINT(WM_MOUSEWHEEL), WPARAM(120 << 16), LPARAM(position))
                }
            }
            self.expect(scroll.documentVisibleRect.minY < end.minY,
                        "a Win32 wheel event scrolls the actual SwiftUI-backed viewport")
            self.writeReceipt()
        }
    }

    private func writeReceipt() {
        parent.close()
        if failures == 0 { results.append("PASS framework integration finished") }
        let receipt = results.joined(separator: "\n") + "\n"
        print(receipt)
        let arguments = CommandLine.arguments
        if let option = arguments.firstIndex(of: "--result"), option + 1 < arguments.count {
            do {
                try receipt.write(toFile: arguments[option + 1], atomically: true, encoding: .utf8)
            } catch {
                print("Could not write test receipt: \(error)")
                exit(1)
            }
        }
        exit(failures == 0 ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = Checks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
