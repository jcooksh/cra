import CraCEF
import Foundation

@MainActor
enum HostedVideoPictureInPictureProof {
    static func run(browser: CraBrowser, first: URL, note: (String) -> Void) async -> String? {
        let root = first.deletingLastPathComponent()
        let clip = root.appendingPathComponent("video-pip")
        browser.loadURL(clip.absoluteString)
        guard await wait({ browser.currentTitle == "Cra embedded video ready" && !browser.isLoading }) else {
            return "The live loopback frame did not play its video"
        }

        browser.requestPictureInPicture(automatic: true)
        try? await Task.sleep(for: .milliseconds(350))
        guard !browser.isInPictureInPicture, browser.currentTitle == "Cra embedded video ready" else {
            return "The automatic action opened Picture in Picture for a muted video"
        }

        browser.requestPictureInPicture(automatic: false)
        guard await wait({ browser.isInPictureInPicture && browser.currentTitle == "Cra embedded video in PiP" }) else {
            return "The original manual action did not open native Picture in Picture for the embedded video"
        }
        browser.requestPictureInPicture(automatic: false)
        guard await wait({ !browser.isInPictureInPicture && browser.currentTitle == "Cra embedded video left PiP" }) else {
            return "The original manual toggle did not close native video Picture in Picture"
        }

        browser.loadURL(clip.absoluteString + "?optout")
        guard await wait({ browser.currentTitle == "Cra embedded video ready" && !browser.isLoading }) else {
            return "The opted-out test video did not play"
        }
        browser.requestPictureInPicture(automatic: false)
        try? await Task.sleep(for: .milliseconds(350))
        guard !browser.isInPictureInPicture, browser.currentTitle == "Cra embedded video ready" else {
            return "The manual action ignored disablePictureInPicture"
        }

        browser.loadURL(clip.absoluteString)
        guard await wait({ browser.currentTitle == "Cra embedded video ready" && !browser.isLoading }) else {
            return "The original video did not return"
        }
        browser.requestPictureInPicture(automatic: false)
        browser.loadURL(first.absoluteString)
        guard await wait({ browser.currentTitle == "Cra DOM first" && !browser.isLoading }),
              !browser.isInPictureInPicture else {
            return "A superseded video request affected the next document"
        }
        note("PASS The original video Picture in Picture action opened and closed Chromium's native window for an iframe; automatic muted, opted-out and stale requests stayed closed")
        return nil
    }

    private static func wait(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<120 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}
