@_spi(WindowsHosting) import AppKit
import Dispatch
import Foundation
import SwiftUI
import WinSDK

private struct Card: View {
    let read: (GeometryProxy) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { g in
                let _ = read(g)
                Rectangle().fill(Color.red).frame(width: g.size.width / 2, height: g.size.height)
            }
            .frame(width: 76, height: 36)
            .offset(x: 17, y: 11)
        }
        .frame(width: 180, height: 100)
        .coordinateSpace(.named("card"))
    }
}

private struct MotionPreferenceProbe: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let report: (Bool) -> Void

    var body: some View {
        let _ = report(reduceMotion)
        return Color.clear.frame(width: 1, height: 1)
    }
}

@MainActor private final class Checks: NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 500),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private var reading: GeometryProxy?
    private lazy var host = NSHostingView(rootView: Card { [weak self] in self?.reading = $0 })
    private var passed: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let opened = PlatformWindow(window: window).open(title: "Cra SwiftUI layout measurements", maximized: true)
        record(opened, "open the geometry test window")
        host.frame = CGRect(x: 110, y: 90, width: 320, height: 200)
        window.contentView?.addSubview(host)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) { self.checkFrames() }
    }

    private func checkFrames() {
        let handle = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
        record(handle != nil && GetForegroundWindow() == handle && IsZoomed(handle) &&
               MonitorFromWindow(handle, DWORD(MONITOR_DEFAULTTOPRIMARY)) ==
               MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)), "primary foreground desktop")
        record(reading?.size == CGSize(width: 76, height: 36) &&
               reading?.frame(in: .local) == CGRect(x: 0, y: 0, width: 76, height: 36), "local layout proposal")
        record(reading?.frame(in: .named("card")) == CGRect(x: 17, y: 11, width: 76, height: 36),
               "offset measured from the named ancestor's top left")
        record(reading?.frame(in: .global) == CGRect(x: 87, y: 61, width: 76, height: 36),
               "global frame measured from the hosting root")
        var systemValue: Bool?
        let nativeValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let raw = MotionPreferenceProbe { systemValue = $0 }
        let systemMotion = NSHostingView(rootView: raw)
        window.contentView?.addSubview(systemMotion)
        record(systemValue == nativeValue, "host injects Windows' actual animation accessibility option")
        var localValue: Bool?
        let overridden = MotionPreferenceProbe { localValue = $0 }.environment(\.accessibilityReduceMotion, !nativeValue)
        let localMotion = NSHostingView(rootView: overridden)
        window.contentView?.addSubview(localMotion)
        record(localValue == !nativeValue && systemValue == nativeValue, "an environment override stays in its SwiftUI subtree")
        checkTextStyles()
        host.frame.size = CGSize(width: 440, height: 260)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) {
            self.record(self.reading?.frame(in: .global) == CGRect(x: 147, y: 91, width: 76, height: 36) &&
                        self.reading?.frame(in: .named("card")).origin == CGPoint(x: 17, y: 11),
                        "resizing updates the global origin and preserves named coordinates")
            self.checkSafeArea()
        }
    }

    private func checkTextStyles() {
        let plain = Text("EEEE").font(.system(size: 32, design: .serif))
        let expanded = plain.tracking(5).fontWeight(.semibold).strikethrough()
        let plainView = NSHostingView(rootView: plain)
        let expandedView = NSHostingView(rootView: expanded)
        expandedView.frame.origin = CGPoint(x: 450, y: 200)
        window.contentView?.addSubview(expandedView)
        let attributes = (expandedView.subviews.first as? NSTextField)?.attributedStringValue.attributes(at: 0, effectiveRange: nil)
        record((attributes?[.font] as? NSFont)?.usesSerif == true &&
               (attributes?[.kern] as? NSNumber)?.doubleValue == 5 &&
               (attributes?[.strikethroughStyle] as? Int) == NSUnderlineStyle.single.rawValue &&
               expandedView.fittingSize.width > plainView.fittingSize.width + 12,
               "host applies native serif and strikethrough attributes and measures tracked text")
    }

    private func checkSafeArea() {
        let controller = NSHostingController(rootView: Color.red.frame(width: 270, height: 342))
        let controllerWindow = NSWindow(contentViewController: controller)
        record(controllerWindow.contentViewController === controller && controllerWindow.contentView === controller.view &&
               controllerWindow.frame.size == CGSize(width: 270, height: 342) &&
               controllerWindow.styleMask == [.titled, .closable, .miniaturizable, .resizable],
               "content-controller window uses its existing view, preferred frame and default caption")
        let hosting = NSHostingView(rootView: Rectangle().fill(Color.red))
        controllerWindow.close()
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = hosting
        window.layoutIfNeeded()
        let top = hosting.safeAreaInsets.top
        record(top > 0 && hosting.safeAreaRegions == .all &&
               hosting.subviews.first?.frame.maxY == hosting.bounds.maxY - top,
               "default hosting layout stays below the real client caption")
        hosting.safeAreaRegions = []
        window.layoutIfNeeded()
        record(hosting.subviews.first?.frame.maxY == hosting.bounds.maxY,
               "disabling safe-area regions allows content through the caption band")
        hosting.safeAreaRegions = .all
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.layoutIfNeeded()
        record(hosting.safeAreaInsets == NSEdgeInsets() && hosting.subviews.first?.frame.maxY == hosting.bounds.maxY,
               "native nonclient caption does not reserve another strip of client area")
        let success = passed.allSatisfy { $0.hasPrefix("PASS ") }
        if success { passed.append("PASS framework integration finished") }
        let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
        try? (passed.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
        exit(success ? 0 : 1)
    }

    private func record(_ result: Bool, _ label: String) { passed.append((result ? "PASS " : "FAIL ") + label) }
}

MainActor.assumeIsolated {
    let checks = Checks()
    NSApplication.shared.delegate = checks
    NSApplication.shared.run()
}
