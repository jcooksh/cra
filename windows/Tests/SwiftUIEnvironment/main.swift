import AppKit
import Dispatch
import Foundation
import Observation
import SwiftUI
import WinSDK

@Observable
private final class Routes {
    var entries: [Foundation.UUID] = [Foundation.UUID()]
    var patterns: [Foundation.UUID: String] = [:]
    var name: String

    init(_ name: String) { self.name = name }
}

private struct RouteEditor: View {
    @Environment(Routes.self) private var store
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedRoute: Foundation.UUID?
    @FocusState private var focusedName: Bool

    var body: some View {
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
            Button("Close") { dismiss() }
        }
        .frame(width: 300, height: 320)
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
        click("Close")
        expect(detached && parent.attachedSheet == nil && !sheet.isVisible && parent.isVisible,
               "environment dismiss ends only the presented native sheet")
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
