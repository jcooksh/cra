import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct OnboardingFixture: View {
    let candidates: [PinCandidate]
    let finish: (Set<String>) -> Void
    @State private var selected: Set<String> = []

    var body: some View {
        PinnedTabsPage(candidates: candidates, icons: [:], selected: selected, c: ImportColors(dark: false),
                       toggle: { if selected.contains($0) { selected.remove($0) } else { selected.insert($0) } },
                       onContinue: { finish(selected) })
            .frame(width: ImportMetrics.columnWidth + 2, height: ImportMetrics.height, alignment: .topLeading)
    }
}

@MainActor
private final class GridChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 40, y: 50, width: 490, height: 560),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let sites = (0..<20).map { index in
        PinCandidate(host: "site\(index).invalid", name: "Site \(index + 1)", url: "https://site\(index).invalid")
    }
    private var submitted: Set<String>?
    private var evidence: [String] = []
    private var pointerDiagnostic: String?
    private var wheelDiagnostics: [String] = []
    private var wheelMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra onboarding pinned tabs"
        window.backgroundColor = .white
        let preview = ZStack {
            Color(red: 1, green: 0, blue: 0)
            Text("Cra").font(.system(size: 31, weight: .bold)).foregroundStyle(Color(red: 0, green: 0, blue: 1))
        }.frame(width: 150, height: 100).mask(ScrollFade())
        window.contentView = NSHostingView(rootView: preview)
        window.makeKeyAndOrderFront(nil)
        later {
            guard let hwnd = self.foreground() else { return self.fail("the fixture owns the foreground") }
            let scale = self.window.backingScaleFactor
            guard SetWindowPos(hwnd, nil, 32, 48, Int32(520 * scale), Int32(620 * scale), UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            else { return self.fail("the fixture displays within the primary work area") }
            self.later {
                self.verifyMask(hwnd: hwnd)
                self.showPinnedTabs()
            }
        }
    }

    private func showPinnedTabs() {
        window.contentView = NSHostingView(rootView: OnboardingFixture(candidates: sites) { [weak self] selection in
            self?.submitted = selection
        })
        later { self.verifyGrid() }
    }

    private func verifyMask(hwnd: HWND) {
        guard let bounds = window.contentView?.bounds, let dc = GetDC(hwnd) else {
            return expect(false, "the original list fade has a visible Windows client area")
        }
        defer { _ = ReleaseDC(hwnd, dc) }
        let scale = window.backingScaleFactor
        let centerX = bounds.midX * scale
        let centerY = bounds.midY * scale
        func sample(_ x: CGFloat, _ y: CGFloat) -> (red: UInt32, green: UInt32, blue: UInt32)? {
            let color = GetPixel(dc, Int32((centerX + x * scale).rounded()), Int32((centerY + y * scale).rounded()))
            guard color != CLR_INVALID else { return nil }
            return (color & 255, color >> 8 & 255, color >> 16 & 255)
        }
        guard let top = sample(-60, -48), let center = sample(-60, 0), let bottom = sample(-60, 47),
              let outside = sample(-78, 0) else { return expect(false, "all mask sampling points are visible") }
        let nativeTextDrawn = (-32...32).contains { x in
            (-20...20).contains { y in
                guard let pixel = sample(CGFloat(x), CGFloat(y)) else { return false }
                return pixel.blue > 150 && pixel.red < 100
            }
        }
        expect((90...248).contains(top.green) && center.red > 170 && center.green < 100 && center.blue < 100 &&
               (90...248).contains(bottom.green) && outside.green > 245 && nativeTextDrawn,
               "the original ScrollFade blends both edges and preserves the visible native text (\(top), \(center), \(bottom), \(outside))")
    }

    private func verifyGrid() {
        verifyMixedTracks()
        guard let hwnd = foreground(), find(window.contentView, as: NSScrollView.self) != nil,
              let first = button("Site 1"), let next = button("Site 2"),
              let fourth = button("Site 4"), let secondRow = button("Site 5"),
              button("Skip") != nil else { return fail("the original pinned tabs screen mounted") }

        let frames = [first, next, fourth, secondRow].map { $0.convert($0.bounds, to: nil) }
        expect(frames.allSatisfy { abs($0.width - 102.5) < 0.3 && abs($0.height - 76) < 0.3 } &&
               abs(frames[1].minX - frames[0].maxX - 10) < 0.3 &&
               abs(frames[2].minX - frames[0].minX - 3 * 112.5) < 0.3 &&
               abs(frames[3].minX - frames[0].minX) < 0.3 &&
               abs(frames[0].minY - frames[3].minY - 86) < 0.3,
               "the original screen places four flexible 102.5-point cards per row with ten-point gaps (\(frames))")

        let corner = first.convert(NSPoint(x: first.bounds.minX + 1, y: first.bounds.minY + 1), to: nil)
        let missesCorner = window.contentView?.hitTest(corner) !== first
        let caption = find(first, as: NSTextField.self, where: { $0.stringValue == "Site 1" })
        var paintedOpacity: Float?
        let presentation = window.addPlatformPresentationObserver { [weak self] in
            guard paintedOpacity == nil, let card = self?.button("Site 1") else { return }
            paintedOpacity = self?.selectionFadeOpacity(in: card)
        }
        guard click(first, hwnd: hwnd) else {
            window.removePlatformPresentationObserver(presentation)
            return fail("the first original pin card receives a native pointer click")
        }
        later {
            self.window.removePlatformPresentationObserver(presentation)
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            self.expect((paintedOpacity != nil) != reduced,
                        reduced ? "the original pin selection honors Windows reduced motion" :
                                  "the original pin selection draws intermediate opacity (\(String(describing: paintedOpacity)))")
            let selectedCard = self.button("Site 1")
            let retainedCaption = self.find(selectedCard, as: NSTextField.self, where: { $0.stringValue == "Site 1" })
            self.expect(missesCorner && selectedCard?.accessibilityValue() as? String == "Selected" &&
                        caption != nil && retainedCaption === caption && self.button("Skip") == nil && self.button("Pin 1") != nil,
                        "the rounded hit shape excludes its corner and a real click selects the pin without replacing the existing label")
            guard let scroll = self.find(self.window.contentView, as: NSScrollView.self),
                  let visibleCard = self.button("Site 5"), self.foreground() == hwnd,
                  self.positionMouse(visibleCard, hwnd: hwnd) else {
                return self.fail("the pointer can reach the owned scrolling list")
            }
            self.wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak checks = self] event in
                guard let self = checks else { return event }
                let hit = self.window.contentView?.hitTest(event.locationInWindow)
                self.wheelDiagnostics.append("wheel \(event.scrollingDeltaY) at \(event.locationInWindow), hit \(String(describing: hit.map { type(of: $0) })), in scroll \(hit?.isDescendant(of: scroll) == true)")
                return event
            }
            var down = Array(repeating: self.mouse(DWORD(MOUSEEVENTF_WHEEL), data: DWORD(bitPattern: -120)), count: 8)
            guard self.send(&down) else { return self.fail("the native wheel reaches the owned grid") }
            self.later {
                guard let last = self.button("Site 20"), self.click(last, hwnd: hwnd) else {
                    self.evidence.append("Scroll viewport \(scroll.documentVisibleRect), document \(String(describing: scroll.documentView?.frame))")
                    return self.fail("native scroll exposes the last original pin card")
                }
                self.later {
                    self.expect(abs(scroll.documentVisibleRect.minY) > 1 &&
                                self.button("Site 20")?.accessibilityValue() as? String == "Selected" &&
                                self.button("Site 1")?.accessibilityValue() as? String == "Selected" &&
                                self.button("Pin 2") != nil,
                                "scroll exposes a later grid row without losing the earlier selected item")
                    guard self.foreground() == hwnd else { return self.fail("the original page still owns the foreground") }
                    var enter = [self.key(WORD(VK_RETURN)), self.key(WORD(VK_RETURN), released: true)]
                    guard self.send(&enter) else { return self.fail("the original continue shortcut receives Return") }
                    self.later {
                        self.expect(self.submitted == [self.sites[0].host, self.sites[19].host],
                                    "the original Pin 2 action submits exactly the two selected sites")
                        self.finish()
                    }
                }
            }
        }
    }

    private func selectionFadeOpacity(in view: NSView) -> Float? {
        if let layer = view.layer, layer.animation(forKey: "SwiftUI.transition.opacity") != nil,
           let opacity = layer.presentation()?.opacity, opacity > 0 && opacity < 1 { return opacity }
        return view.subviews.lazy.compactMap { self.selectionFadeOpacity(in: $0) }.first
    }

    private func verifyMixedTracks() {
        let layout = NSHostingView(rootView: LazyVGrid(columns: [GridItem(.fixed(18), spacing: 7),
                                                                GridItem(.flexible(minimum: 11, maximum: 44), spacing: 5),
                                                                GridItem(.fixed(23))], alignment: .leading, spacing: 6) {
            ForEach(0..<4) { index in Button("Cell \(index)") {}.frame(maxWidth: .infinity).frame(height: 12) }
        }.frame(width: 100))
        layout.layoutSubtreeIfNeeded()
        func cell(_ index: Int) -> CGRect? {
            guard let view = find(layout, as: NSButton.self, where: { $0.title == "Cell \(index)" }) else { return nil }
            return view.convert(view.bounds, to: layout)
        }
        guard let first = cell(0), let centered = cell(1), let last = cell(2), let secondRow = cell(3) else {
            return expect(false, "a grid with mixed track limits mounts its keyed cells")
        }
        expect(abs(first.width - 18) < 0.01 && abs(centered.width - 44) < 0.01 && abs(last.width - 23) < 0.01 &&
               abs(centered.minX - first.maxX - 7) < 0.01 && abs(last.minX - centered.maxX - 5) < 0.01 &&
               abs(first.minY - secondRow.minY - 18) < 0.01,
               "fixed tracks, a capped flexible track and a ragged row keep their actual dimensions")
    }

    private func button(_ title: String) -> NSButton? {
        find(window.contentView, as: NSButton.self, where: { $0.accessibilityLabel() == title })
    }

    private func find<T>(_ view: NSView?, as type: T.Type, where matches: (T) -> Bool = { _ in true }) -> T? {
        guard let view else { return nil }
        if let value = view as? T, matches(value) { return value }
        for child in view.subviews {
            if let result = find(child, as: type, where: matches) { return result }
        }
        return nil
    }

    private func foreground() -> HWND? {
        guard let hwnd = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              hwnd == GetForegroundWindow(), IsWindowVisible(hwnd) else { return nil }
        return hwnd
    }

    private func positionMouse(_ view: NSView, hwnd: HWND) -> Bool {
        guard foreground() == hwnd, view.window === window, !view.visibleRect.isEmpty else {
            pointerDiagnostic = "active=\(foreground() == hwnd), visible=\(view.visibleRect), view frame=\(view.frame)"
            return false
        }
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return false }
        let point = view.convert(NSPoint(x: view.visibleRect.midX, y: view.visibleRect.midY), to: nil)
        let scale = window.backingScaleFactor
        var screen = POINT(x: Int32((point.x * scale).rounded()), y: client.bottom - Int32((point.y * scale).rounded()))
        guard ClientToScreen(hwnd, &screen) else { return false }
        let hit = WindowFromPoint(screen)
        guard hit == hwnd else {
            var name = [WCHAR](repeating: 0, count: 128)
            let length = GetClassNameW(hit, &name, Int32(name.count))
            pointerDiagnostic = "client=\(client), view point=\(point), screen point=\(screen), scale=\(scale), class=\(String(decoding: name.prefix(Int(max(0, length))), as: UTF16.self))"
            return false
        }
        return SetCursorPos(screen.x, screen.y)
    }

    private func click(_ view: NSView, hwnd: HWND) -> Bool {
        guard positionMouse(view, hwnd: hwnd) else { return false }
        var inputs = [mouse(DWORD(MOUSEEVENTF_LEFTDOWN)), mouse(DWORD(MOUSEEVENTF_LEFTUP))]
        return send(&inputs)
    }

    private func mouse(_ flags: DWORD, data: DWORD = 0) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_MOUSE)
        event.mi.dwFlags = flags
        event.mi.mouseData = data
        return event
    }

    private func key(_ code: WORD, released: Bool = false) -> INPUT {
        var event = INPUT()
        event.type = DWORD(INPUT_KEYBOARD)
        event.ki.wVk = code
        event.ki.dwFlags = released ? DWORD(KEYEVENTF_KEYUP) : 0
        return event
    }

    private func send(_ inputs: inout [INPUT]) -> Bool {
        SendInput(UINT(inputs.count), &inputs, Int32(MemoryLayout<INPUT>.size)) == UINT(inputs.count)
    }

    private func later(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
    }

    private func expect(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }
    private func fail(_ label: String) {
        expect(false, label)
        if let pointerDiagnostic { evidence.append(pointerDiagnostic) }
        if !wheelDiagnostics.isEmpty { evidence += wheelDiagnostics }
        finish()
    }

    private func finish() {
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        let passed = evidence.count == 7 && evidence.allSatisfy { $0.hasPrefix("PASS ") }
        if passed { evidence.append("PASS framework integration finished") }
        let output = evidence.joined(separator: "\n") + "\n"
        print(output)
        if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
            try? output.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        exit(passed ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = GridChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
