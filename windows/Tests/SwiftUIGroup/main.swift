import AppKit
import Dispatch
import Foundation
import Observation
import SwiftUI
#if os(Windows)
import WinSDK
#endif

@Observable
@MainActor
private final class Model {
    var leading = true
    var trailing = false
    var query = ""
    var matched = false
    var disabled = true
    var appearances = 0
    var available: [String: ProbeView] = [:]
}

private final class ProbeView: NSView {
    let name: String
    var enabled = true

    init(_ name: String) {
        self.name = name
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }
}

private struct Probe: NSViewRepresentable {
    let name: String
    let model: Model

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView(name)
        model.available[name] = view
        return view
    }

    func updateNSView(_ nsView: ProbeView, context: Context) {
        nsView.enabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProbeView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 20, height: proposal.height ?? 14)
    }
}

private struct MemberStyle: ViewModifier {
    @State private var width: CGFloat
    @Environment(\.isEnabled) private var enabled

    init(width: CGFloat) {
        _width = State(initialValue: width)
    }

    func body(content: Content) -> some View {
        content.frame(width: width, height: 32)
            .background(enabled ? Color.white : Color(red: 1, green: 0, blue: 0), in: Rectangle())
    }
}

private struct GroupScreen: View {
    let model: Model

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 5) {
                Probe(name: "before", model: model).frame(width: 20, height: 14)
                Group {
                    if model.leading {
                        Probe(name: "left", model: model)
                    } else {
                        Probe(name: "alternate", model: model)
                    }
                    Group {
                        Probe(name: "middle", model: model)
                        if model.trailing { Probe(name: "right", model: model) }
                    }
                }
                .onAppear { model.appearances += 1 }
                .modifier(MemberStyle(width: model.leading ? 48 : 90))
                .disabled(model.disabled)
                Probe(name: "after", model: model).frame(width: 20, height: 14)
            }
            SettingsSearchContent(query: model.query, hasResults: model.matched) {
                Text("Result row").font(.system(size: 13))
                Probe(name: "result", model: model).frame(width: 45, height: 16)
            }
        }
        .frame(width: 480, height: 180)
        .background(Color.white)
    }
}

@MainActor
private final class Checks: NSObject, NSApplicationDelegate {
    private let model = Model()
    private let window = NSWindow(contentRect: CGRect(x: 120, y: 100, width: 620, height: 400),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private var results: [String] = []
    private weak var original: ProbeView?
    private weak var middle: ProbeView?
    private weak var tail: ProbeView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingView(rootView: GroupScreen(model: model))
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 620, height: 400))
        hosting.frame = CGRect(x: 25, y: 25, width: 480, height: 180)
        window.contentView?.addSubview(hosting)
        #if os(Windows)
        guard PlatformWindow(window: window).open(title: "Original Cra settings search", maximized: true) else {
            return finish()
        }
        #else
        window.setFrameOrigin(CGPoint(x: -10000, y: -10000))
        window.alphaValue = 0
        window.orderBack(nil)
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(275)) { self.initial() }
    }

    private func initial() {
        #if os(Windows)
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
                MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { return finish() }
        #endif
        original = model.available["left"]
        middle = model.available["middle"]
        tail = model.available["after"]
        expect(row(["before", "left", "middle", "after"]), "Nested Group members share HStack spacing and receive separate frames")
        expect(original?.enabled == false && middle?.enabled == false && tail?.enabled == true && model.appearances == 1,
               "Group distributes its environment and appears once (\(model.appearances), \(String(describing: original?.enabled)), \(String(describing: middle?.enabled)))")
        #if os(Windows)
        expect(settingsText().contains("Type what you’re looking for: a setting, a switch or a tab."),
               "Original Settings search displays its initial hint")
        expect(redBackground(for: "left") && redBackground(for: "middle"), "Each Group member paints its own native background")
        #endif
        model.leading = false
        model.trailing = true
        model.disabled = false
        model.query = "nothing found"
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(175)) { self.changed() }
    }

    private func changed() {
        expect(row(["before", "alternate", "middle", "right", "after"]),
               "New branches retain the width seeded by the custom modifier and preserve stack spacing")
        #if os(Windows)
        expect(!redBackground(for: "middle"), "The custom modifier reads the updated environment and changes its painted fill")
        #endif
        expect(middle === model.available["middle"] && tail === model.available["after"] &&
               original?.window == nil && model.available["alternate"] !== original &&
               model.available["alternate"]?.enabled == true && model.available["right"]?.enabled == true &&
               model.appearances == 1, "Replacing a branch preserves its unaffected siblings and mounts new identities (\(model.appearances), middle \(middle === model.available["middle"]), tail \(tail === model.available["after"]), detached \(original?.window == nil))")
        #if os(Windows)
        expect(settingsText().contains("No settings match “nothing found”."), "Original Settings search displays its matching empty result")
        #endif
        model.matched = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(175)) {
            self.expect(self.model.available["result"]?.window === self.window, "Original Settings search mounts its result content")
            #if os(Windows)
            self.expect(self.settingsText().contains("Result row"), "Settings result branch mounts more than one sibling")
            #endif
            self.finish()
        }
    }

    private func row(_ names: [String]) -> Bool {
        let frames = names.compactMap { name -> CGRect? in
            guard let view = model.available[name], view.window === window else { return nil }
            return view.convert(view.bounds, to: nil)
        }
        guard frames.count == names.count else { return false }
        return abs(frames[0].width - 20) < 1 &&
            frames.dropFirst().dropLast().allSatisfy { abs($0.width - 48) < 1 && abs($0.height - 32) < 1 } &&
            zip(frames, frames.dropFirst()).allSatisfy { abs($1.minX - $0.maxX - 5) < 1 && abs($0.midY - $1.midY) < 1 }
    }

    #if os(Windows)
    private func settingsText() -> [String] {
        func text(in view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(text)
        }
        return window.contentView.map(text) ?? []
    }

    private func redBackground(for name: String) -> Bool {
        guard let view = model.available[name], let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self) else { return false }
        _ = UpdateWindow(hwnd)
        guard let dc = GetDC(hwnd) else { return false }
        defer { _ = ReleaseDC(hwnd, dc) }
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let scale = window.backingScaleFactor
        let rgb = GetPixel(dc, Int32((point.x * scale).rounded()),
                           Int32(((window.frame.height - point.y) * scale).rounded()))
        return rgb & 255 > 145 && (rgb >> 8) & 255 < 120 && (rgb >> 16) & 255 < 120
    }
    #endif

    private func expect(_ value: Bool, _ detail: String) { results.append((value ? "PASS " : "FAIL ") + detail) }

    private func finish() {
        #if os(Windows)
        let count = 10
        #else
        let count = 5
        #endif
        let success = results.count == count && results.allSatisfy { $0.hasPrefix("PASS ") }
        if success { results.append("PASS framework integration finished") }
        if CommandLine.arguments.count > 1 {
            try? (results.joined(separator: "\n") + "\n").write(to: URL(fileURLWithPath: CommandLine.arguments.last!),
                                                                atomically: true, encoding: .utf8)
        } else {
            results.forEach { print($0) }
        }
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    #if !os(Windows)
    application.setActivationPolicy(.prohibited)
    #endif
    let checks = Checks()
    application.delegate = checks
    application.run()
}
