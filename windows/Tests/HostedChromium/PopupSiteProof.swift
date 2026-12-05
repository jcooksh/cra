import AppKit
import CraCEF
import Foundation

@MainActor
final class HostedPopupSiteProof {
    private var ids: [NSNumber] = []
    private var urls: [String] = []

    func update(ids: [NSNumber], urls: [String]) {
        self.ids = ids
        self.urls = urls
    }

    func run(browser: CraBrowser, first: URL, note: (String) -> Void) async -> String? {
        let origin = first.deletingLastPathComponent()
        let source = origin.appendingPathComponent("popup-source")
        let destination = origin.appendingPathComponent("blocked-popup-destination")
        browser.loadURL(source.absoluteString)
        guard await wait({ browser.currentURL == source.absoluteString && !browser.isLoading }),
              !browser.popupsAllowed else {
            return "The disposable site did not start with Chromium's default popup blocker"
        }

        browser.executeJavaScript("window.open('/blocked-popup-destination', '_blank')")
        guard await wait({ self.ids.count == 1 && self.urls == [destination.absoluteString] }) else {
            return "Chromium did not deliver the blocked popup to the original Swift delegate"
        }

        browser.setPopupsAllowed(true)
        guard browser.popupsAllowed else {
            return "The original allow action did not change Chromium's site exception"
        }
        browser.loadURL(first.absoluteString)
        guard await wait({ browser.currentURL == first.absoluteString && !browser.isLoading && self.urls.isEmpty }),
              browser.popupsAllowed else {
            return "Same-site navigation lost the exception or kept an earlier blocked popup"
        }

        guard var otherOrigin = URLComponents(url: source, resolvingAgainstBaseURL: false) else {
            return "Missing loopback fixture URL"
        }
        otherOrigin.host = "localhost"
        guard let other = otherOrigin.url else { return "Missing alternate loopback origin" }
        browser.loadURL(other.absoluteString)
        guard await wait({ browser.currentURL == other.absoluteString && !browser.isLoading }),
              !browser.popupsAllowed else {
            return "The permission leaked to the alternate loopback origin"
        }

        browser.loadURL(source.absoluteString)
        guard await wait({ browser.currentURL == source.absoluteString && !browser.isLoading }),
              browser.popupsAllowed else {
            return "Returning to the original site lost its popup exception"
        }
        browser.setPopupsAllowed(false)
        let privatePage = CraBrowser(frame: .zero, url: source.absoluteString, delegate: nil,
                                     incognito: true, profilePath: browser.profilePath, history: nil)
        defer { privatePage.close() }
        guard await wait({ privatePage.currentURL == source.absoluteString && !privatePage.isLoading }),
              !browser.popupsAllowed, !privatePage.popupsAllowed else {
            return "Clearing the original exception did not restore Chromium's default in both profiles"
        }
        privatePage.setPopupsAllowed(true)
        guard privatePage.popupsAllowed && !browser.popupsAllowed else {
            return "A popup exception from the private page leaked into its regular profile"
        }
        note("PASS Chromium reported its blocked popup and used the original per-site allow/reset actions without leaking across origins or profiles")
        return nil
    }

    private func wait(_ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(7)
        while Date() < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}
