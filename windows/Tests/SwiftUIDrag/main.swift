import AppKit
import Foundation
import SwiftUI
import WinSDK

private struct DragFixture: View {
    let movePanel: @MainActor ((from: CGPoint, to: CGPoint)?) -> Void
    let headerButton: @MainActor () -> Void
    let setGrain: @MainActor (Double) -> Void

    var body: some View {
        VStack(spacing: 30) {
            HStack {
                Spacer()
                Button("Header control", action: headerButton).accessibilityLabel("Header control")
                Spacer()
            }
            .frame(width: 260, height: 60)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.2)).gesture(boostPanelDragGesture(movePanel)))
            .accessibilityLabel("Boost background")

            Circle().fill(Color(white: 0.75))
                .frame(width: 100, height: 100)
                .contentShape(Circle())
                .accessibilityLabel("Grain dial face")
                .gesture(grainDialDragGesture(center: CGPoint(x: 50, y: 50), update: setGrain))
                .rotationEffect(.degrees(90))
        }
    }
}

@MainActor
private final class DragChecks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 30, y: 30, width: 520, height: 350),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private var panelDrag = BoostPanelDrag()
    private var moves = 0
    private var endings = 0
    private var clicks = 0
    private var grain: [Double] = []
    private var evidence: [String] = []
    private var mouseDown = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Cra Boost panel and grain dial gestures"
        window.backgroundColor = .white
        window.contentView = NSHostingView(rootView: DragFixture(movePanel: { [weak self] in self?.movePanel($0) },
                                                                 headerButton: { [weak self] in self?.clicks += 1 },
                                                                 setGrain: { [weak self] in self?.grain.append($0) }))
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600)) {
            guard let hwnd = self.foreground() else { return self.fail("the dedicated fixture owns the foreground") }
            _ = ShowWindow(hwnd, SW_RESTORE)
            let scale = self.window.backingScaleFactor
            guard SetWindowPos(hwnd, nil, 75, 85, Int32(520 * scale), Int32(350 * scale), UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            else { return self.fail("the window fits on the primary work area") }
            self.later { self.pressHeaderControl() }
        }
    }

    private func movePanel(_ drag: (from: CGPoint, to: CGPoint)?) {
        if drag != nil { moves += 1 }
        else { endings += 1 }
        if let origin = panelDrag.origin(for: drag, panel: window.frame) { window.setFrameOrigin(origin) }
    }

    private func pressHeaderControl() {
        window.layoutIfNeeded()
        guard let hwnd = foreground(), let button = view(label: "Header control"),
              let center = point(view: button, x: button.bounds.width / 2, y: button.bounds.height / 2, in: hwnd),
              move(to: center), sendButton(down: true), sendButton(down: false) else {
            return fail("the pointer clicks the real header button")
        }
        later {
            self.expect(self.clicks == 1 && self.moves == 0, "a nested control keeps its own click in the Boost header")
            self.dragHeader()
        }
    }

    private func dragHeader() {
        guard let hwnd = foreground(), let header = view(label: "Boost background"),
              let start = point(view: header, x: 20, y: header.bounds.height / 2, in: hwnd),
              let frame = rect(of: hwnd), move(to: start), sendButton(down: true) else { return fail("the pointer presses the Boost background") }
        later {
            guard self.move(to: POINT(x: start.x + 1, y: start.y)) else { return self.fail("one-pixel move delivered") }
            self.later {
                self.expect(self.moves == 0 && self.endings == 0, "a sub-threshold move leaves the Boost panel still")
                let scale = self.window.backingScaleFactor
                let step1 = POINT(x: start.x + Int32(20 * scale), y: start.y + Int32(12 * scale))
                let step2 = POINT(x: start.x + Int32(46 * scale), y: start.y + Int32(28 * scale))
                let step3 = POINT(x: start.x + Int32(72 * scale), y: start.y + Int32(43 * scale))
                guard self.move(to: step1) else { return self.fail("first captured Boost move delivered") }
                self.later {
                    guard self.move(to: step2) else { return self.fail("second captured Boost move delivered") }
                    self.later {
                        guard self.move(to: step3) else { return self.fail("third captured Boost move delivered") }
                        self.later {
                            guard self.sendButton(down: false), let after = self.rect(of: hwnd) else {
                                return self.fail("the Boost drag releases the pointer")
                            }
                            self.later {
                                let deltaX = after.left - frame.left
                                let deltaY = after.top - frame.top
                                self.expect(abs(deltaX - (step3.x - start.x)) <= 2 && abs(deltaY - (step3.y - start.y)) <= 2,
                                            "the original Boost panel drag follows all physical moves without feedback (\(deltaX), \(deltaY))")
                                self.expect(self.moves >= 3 && self.endings == 1,
                                            "the original Boost gesture recognises the drag and ends exactly once")
                                self.dragGrain()
                            }
                        }
                    }
                }
            }
        }
    }

    private func dragGrain() {
        window.layoutIfNeeded()
        guard let hwnd = foreground(), let dial = view(label: "Grain dial face"),
              let start = point(view: dial, x: 50, y: 16, in: hwnd),
              let quarter = point(view: dial, x: 84, y: 50, in: hwnd),
              let beyond = point(view: dial, x: 50, y: 122, in: hwnd),
              move(to: start), sendButton(down: true) else { return fail("the pointer presses the rotated grain dial") }
        later {
            let first = self.grain.first
            self.expect(first.map { $0 < 0.03 || $0 > 0.97 } == true,
                        "zero-distance drag starts on the rotated dial’s twelve-o'clock point")
            guard self.move(to: quarter) else { return self.fail("pointer reaches a quarter turn") }
            self.later {
                guard self.move(to: beyond) else { return self.fail("pointer moves beyond the dial while captured") }
                self.later {
                    guard self.sendButton(down: false) else { return self.fail("the rotated dial releases the pointer") }
                    self.later {
                        self.expect(self.grain.contains { abs($0 - 0.25) < 0.03 } &&
                                    self.grain.last.map { abs($0 - 0.5) < 0.03 } == true,
                                    "the original grain mapping follows rotated local coordinates beyond the initial hit (\(self.grain))")
                        self.finish()
                    }
                }
            }
        }
    }

    private func foreground() -> HWND? {
        guard let handle = window.nativeWindowHandle else { return nil }
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        return GetForegroundWindow() == hwnd ? hwnd : nil
    }

    private func view(label: String, in node: NSView? = nil) -> NSView? {
        guard let current = node ?? window.contentView else { return nil }
        if current.accessibilityLabel() == label { return current }
        return current.subviews.lazy.compactMap { self.view(label: label, in: $0) }.first
    }

    private func point(view: NSView, x: CGFloat, y: CGFloat, in hwnd: HWND) -> POINT? {
        var client = RECT()
        guard GetClientRect(hwnd, &client) else { return nil }
        let point = view.convert(NSPoint(x: view.bounds.minX + x,
                                         y: view.isFlipped ? view.bounds.minY + y : view.bounds.maxY - y), to: nil)
        let scale = window.backingScaleFactor
        var screen = POINT(x: Int32((point.x * scale).rounded()), y: client.bottom - Int32((point.y * scale).rounded()))
        return ClientToScreen(hwnd, &screen) ? screen : nil
    }

    private func rect(of hwnd: HWND) -> RECT? {
        var rect = RECT()
        return GetWindowRect(hwnd, &rect) ? rect : nil
    }

    private func move(to point: POINT) -> Bool { SetCursorPos(point.x, point.y) }

    private func sendButton(down: Bool) -> Bool {
        var input = INPUT()
        input.type = DWORD(INPUT_MOUSE)
        input.mi.dwFlags = down ? DWORD(MOUSEEVENTF_LEFTDOWN) : DWORD(MOUSEEVENTF_LEFTUP)
        guard SendInput(1, &input, Int32(MemoryLayout<INPUT>.size)) == 1 else { return false }
        mouseDown = down
        return true
    }

    private func later(_ action: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(70), execute: action)
    }

    private func expect(_ condition: Bool, _ label: String) { evidence.append((condition ? "PASS " : "FAIL ") + label) }

    private func fail(_ label: String) {
        if mouseDown { _ = sendButton(down: false) }
        expect(false, label)
        finish()
    }

    private func finish() {
        let passed = evidence.count == 6 && evidence.allSatisfy { $0.hasPrefix("PASS ") }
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
    let test = DragChecks()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
