import AppKit
import Foundation
import Observation
import SwiftUI
import WinSDK

private struct CaptionKey: EnvironmentKey {
    static let defaultValue = "Default title"
}

extension EnvironmentValues {
    fileprivate var testCaption: String {
        get { self[CaptionKey.self] }
        set { self[CaptionKey.self] = newValue }
    }
}

@Observable
private final class Model {
    var caption = "Initial title"
    var disabled = false
    var includeDialog = true
    var includeControl = true
    var id = 0
    var rowCount = 14
    var updateOnly = "A"
}

@MainActor
private final class NativeEvents {
    var made: [ObjectIdentifier] = []
    var updated: [ObjectIdentifier] = []
    var destroyed: [ObjectIdentifier] = []
    var proposals: [ProposedViewSize] = []
    var clicked: [String] = []
    weak var button: NSButton?
}

private final class ProbeButton: NSButton {
    weak var events: NativeEvents?
}

private struct NativeButton: NSViewRepresentable {
    @Environment(\.testCaption) private var caption
    let events: NativeEvents
    let model: Model

    final class Coordinator: NSObject {
        var action: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ProbeButton {
        let button = ProbeButton()
        button.setButtonType(.momentaryPushIn)
        button.toolTip = "Owned by the represented control"
        button.setAccessibilityLabel("Represented button")
        button.target = context.coordinator
        button.action = Selector(Coordinator.self) { $0.action() }
        events.made.append(ObjectIdentifier(context.coordinator))
        events.button = button
        return button
    }

    func updateNSView(_ button: ProbeButton, context: Context) {
        events.updated.append(ObjectIdentifier(context.coordinator))
        button.title = caption + " " + model.updateOnly
        button.isEnabled = context.environment.isEnabled
        context.coordinator.action = { events.clicked.append(caption) }
        button.events = events
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProbeButton, context: Context) -> CGSize? {
        events.proposals.append(proposal)
        return CGSize(width: min(120, proposal.width ?? 120), height: 31)
    }

    static func dismantleNSView(_ button: ProbeButton, coordinator: Coordinator) {
        button.events?.destroyed.append(ObjectIdentifier(coordinator))
        button.target = nil
        coordinator.action = {}
    }
}

private struct TestContent: View {
    let model: Model
    let events: NativeEvents

    var body: some View {
        VStack {
            if model.includeDialog {
                DialogScrollContent(width: 260, maximumHeight: 108) {
                    VStack(spacing: 3) {
                        ForEach(0..<model.rowCount, id: \.self) { index in
                            Button("Dialog row \(index)") {}
                                .frame(width: 200, height: 25)
                        }
                    }
                }
            }
            if model.includeControl {
                VStack {
                    NativeButton(events: events, model: model)
                        .id(model.id)
                }
                .disabled(model.disabled)
                .environment(\.testCaption, model.caption)
            }
        }
    }
}

@MainActor
final class RepresentableChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 140, y: 120, width: 720, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let model = Model()
    private let events = NativeEvents()
    private var host: NSHostingView<TestContent>?
    private var results: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = NSHostingView(rootView: TestContent(model: model, events: events))
        self.host = host
        window.contentView = host
        guard PlatformWindow(window: window).open(title: "Original Cra dialog representable", maximized: true) else { finish(); return }
        Task { await verify() }
    }

    private func verify() async {
        try? await Task.sleep(for: .milliseconds(300))
        guard let host,
              let owner = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == owner, IsZoomed(owner),
              MonitorFromWindow(owner, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)),
              let original = descendant(NSScrollView.self, in: host), let document = original.documentView,
              let button = events.button, let firstTarget = button.target,
              events.made.count == 1, let first = events.made.first else {
            finish()
            return
        }
        check(original.frame.size == CGSize(width: 260, height: 108) && document.frame.height > 300 &&
              original.hasVerticalScroller, "Original DialogScrollContent's max-height proposal creates its real AppKit document")

        let before = original.contentView.bounds.origin
        let sent = scrollWheel(in: original, owner: owner)
        try? await Task.sleep(for: .milliseconds(180))
        check(sent && original.contentView.bounds.origin != before,
              "Physical primary wheel moves the original represented AppKit scroll view")

        check(button.title == "Initial title A" && button.toolTip == "Owned by the represented control" &&
              button.accessibilityLabel() == "Represented button" && button.frame.height == 31 &&
              events.proposals.contains(where: { $0.width != nil }),
              "Representable receives real environment and proposed size while retaining its native properties")

        model.caption = "Updated title"
        model.disabled = true
        model.rowCount = 18
        try? await Task.sleep(for: .milliseconds(130))
        button.performClick(nil)
        check(events.button === button && descendant(NSScrollView.self, in: host) === original &&
              original.documentView === document && document.frame.height > 450 &&
              button.title == "Updated title A" && !button.isEnabled && events.clicked.isEmpty &&
              events.made == [first] && events.updated.allSatisfy { $0 == first },
              "Rerender keeps both original NSViews and coordinator and delivers updated inherited disabled state")

        model.updateOnly = "B"
        try? await Task.sleep(for: .milliseconds(130))
        check(button.title == "Updated title B", "Native update reads participate in hosted Observation tracking")

        model.disabled = false
        try? await Task.sleep(for: .milliseconds(130))
        button.performClick(nil)
        check(button.isEnabled && events.clicked == ["Updated title"], "Reenabled native target invokes the same coordinator")

        model.id = 1
        try? await Task.sleep(for: .milliseconds(130))
        guard let replacement = events.button, events.made.count == 2, let second = events.made.last else { finish(); return }
        check(replacement !== button && replacement.target !== firstTarget && second != first && events.destroyed == [first] && button.superview == nil,
              "An explicit identity change dismantles the old native view before replacing it")

        model.includeControl = false
        model.includeDialog = false
        try? await Task.sleep(for: .milliseconds(130))
        check(events.destroyed == [first, second] && replacement.superview == nil && original.superview == nil,
              "Conditional ancestor removal dismantles its represented views exactly once")
        finish()
    }

    private func descendant<T: NSView>(_ type: T.Type, in root: NSView) -> T? {
        if let view = root as? T { return view }
        for child in root.subviews {
            if let view = descendant(type, in: child) { return view }
        }
        return nil
    }

    private func scrollWheel(in view: NSView, owner: HWND) -> Bool {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let scale = window.backingScaleFactor
        var cursor = POINT(x: Int32((point.x * scale).rounded()), y: Int32(((window.frame.height - point.y) * scale).rounded()))
        guard ClientToScreen(owner, &cursor), WindowFromPoint(cursor) == owner, SetCursorPos(cursor.x, cursor.y) else { return false }
        var event = INPUT()
        event.type = DWORD(INPUT_MOUSE)
        event.mi.mouseData = DWORD(bitPattern: -Int32(WHEEL_DELTA))
        event.mi.dwFlags = DWORD(MOUSEEVENTF_WHEEL)
        return SendInput(1, &event, Int32(MemoryLayout<INPUT>.size)) == 1
    }

    private func check(_ passed: Bool, _ label: String) { results.append((passed ? "PASS " : "FAIL ") + label) }

    private func finish() {
        let ok = results.count == 8 && results.allSatisfy { $0.hasPrefix("PASS ") }
        if ok { results.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let checks = RepresentableChecks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
