import AppKit
import CraCEF
import Foundation

@MainActor
final class HostedPageBackgroundProof {
    var reports: [String] = []
    private var sampledToolbar: String?

    func run(browser: CraBrowser, first: URL, note: (String) -> Void) async -> String? {
        let originalMode = CraCEFRuntime.websiteAppearance()
        let originalAppearance = NSApplication.shared.appearance
        defer {
            CraCEFRuntime.setWebsiteAppearance(originalMode)
            NSApplication.shared.appearance = originalAppearance
        }
        CraCEFRuntime.setWebsiteAppearance(0)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        guard canvas(red: 0) else { return "Automatic canvas did not follow the application dark appearance" }
        CraCEFRuntime.setWebsiteAppearance(1)
        guard canvas(red: 1) else { return "Light websites did not override the application's dark canvas" }
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        CraCEFRuntime.setWebsiteAppearance(2)
        guard canvas(red: 0) else { return "Dark websites did not override the application's light canvas" }
        browser.probeBackgroundColor()

        let base = first.deletingLastPathComponent()
        browser.loadURL(base.appendingPathComponent("page-background-color").absoluteString)
        guard await wait(until: { self.reports.last == "#2468AE" && browser.currentTitle == "Cra fixture background" }) else {
            return "Chromium did not report the loopback document's initial background: \(reports)"
        }
        browser.executeJavaScript("document.documentElement.style.background = '#A53C71'")
        guard await wait(until: { self.reports.last == "#A53C71" }) else {
            return "Chromium did not observe the document's background change: \(reports)"
        }
        let beforeProbe = reports.count
        browser.probeBackgroundColor()
        guard await wait(until: { self.reports.count > beforeProbe && self.reports.last == "#A53C71" }) else {
            return "The original probe did not re-emit the live document's background"
        }

        ToolbarSampler.sample(browser, background: { [weak self] in self?.reports.last }) { [weak self] color in
            self?.sampledToolbar = color
        }
        guard await wait(until: { self.sampledToolbar != nil }), sampledToolbar == "#64B574" else {
            return "The original toolbar sampled \(sampledToolbar ?? "no pixels") for the green page corner"
        }
        note("PASS The original toolbar captured and cropped the live Chromium page's green corner")

        let beforeNavigation = reports.count
        browser.loadURL(base.appendingPathComponent("page-background-superseded").absoluteString)
        guard await wait(until: { self.reports.dropFirst(beforeNavigation).contains("") }) else {
            return "A new document navigation did not clear the original delegate's color"
        }
        browser.loadURL(base.appendingPathComponent("page-background-white").absoluteString)
        guard await wait(until: { self.reports.last == "#FFFFFF" && browser.currentTitle == "Cra fixture white" }) else {
            return "The default document stayed dark or did not replace the previous color: \(reports)"
        }
        guard reports.dropFirst(beforeNavigation).allSatisfy({ $0.isEmpty || $0 == "#FFFFFF" }) else {
            return "A previous or superseded document reported its color after navigation began: \(reports)"
        }
        note("PASS Chromium reported original page backgrounds, reset on navigation, and kept its dark startup canvas separate")
        return nil
    }

    private func canvas(red: CGFloat) -> Bool {
        guard let color = CraBrowser.pageCanvasColor.usingColorSpace(.sRGB) else { return false }
        return color.redComponent == red && color.greenComponent == red && color.blueComponent == red
    }

    private func wait(until predicate: () -> Bool) async -> Bool {
        for _ in 0..<50 {
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
