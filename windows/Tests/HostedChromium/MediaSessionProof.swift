#if CRA_VERIFY_MEDIA_SESSION
import CraCEF
import Foundation

@MainActor
final class HostedMediaSessionProof: CraBrowserDelegate {
    private var card = PlayerCardSession()
    private var changes: [PlayerCardSession.Change] = []
    private var lastState: CraMediaSessionState?
    private var controlsChanged = 0

    func run(page: CraBrowser, first: URL, click: () -> Bool, note: (String) -> Void) async -> String? {
        let delegate = page.delegate
        page.delegate = self
        defer { page.delegate = delegate }
        guard page.reportsMediaSession else { return "Chromium did not register the hosted media session observer" }
        let media = first.deletingLastPathComponent().appendingPathComponent("media-session")
        page.loadURL(media.absoluteString)
        guard await wait({ page.currentTitle == "Cra Media Session Ready" }), changes.isEmpty,
              click(), await wait({ self.changes.last == .show(playing: true) }) else {
            return "Clicking the fixture failed to make a controllable Chromium session: \(changes), \(page.currentTitle)"
        }
        guard let actions = await query(page)?["actions"] as? [String],
              ["play", "pause", "nexttrack"].allSatisfy(actions.contains),
              await query(page, action: "unavailable-test-action") == nil else {
            return "The owned page offered incorrect media actions"
        }
        guard let next = await query(page, action: "nexttrack"), next["handled"] as? Bool == true,
              await wait({ page.currentTitle == "Cra Media Session Next" }) else {
            return "Chromium did not invoke the page's registered next-track handler"
        }
        guard let pause = await query(page, action: "pause"), pause["handled"] as? Bool == true,
              await wait({ self.changes.last == .show(playing: false) && page.currentTitle == "Cra Media Session Paused" }),
              let play = await query(page, action: "play"), play["handled"] as? Bool == true,
              await wait({ self.changes.last == .show(playing: true) && page.currentTitle == "Cra Media Session Playing" }) else {
            return "The original player policy did not follow the renderer pausing and resuming: \(changes), \(page.currentTitle)"
        }
        page.loadURL(first.absoluteString)
        guard await wait({ self.changes.last == .removeLater && page.currentTitle == "Cra DOM first" }),
              lastState == .inactive, controlsChanged > 0,
              let actions = await query(page)?["actions"] as? [String], !actions.contains("nexttrack") else {
            return "The old document's controls or active card survived navigation: \(changes), \(page.currentTitle)"
        }
        note("PASS Chromium media session drove original playing, paused, resumed and removal policy; next-track invoked the hosted document's own handler.")
        return nil
    }

    private func wait(_ ready: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if ready() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func query(_ page: CraBrowser, action: String? = nil) async -> [String: Any]? {
        let request = action.map { "{\"action\":\"\($0)\"}" } ?? "{}"
        return await withCheckedContinuation { continuation in
            page.sendDevToolsMethod("Cra.mediaSession", params: request) { reply, error in
                guard error == nil, let reply else { continuation.resume(returning: nil); return }
                continuation.resume(returning: (try? JSONSerialization.jsonObject(with: Data(reply.utf8))) as? [String: Any])
            }
        }
    }

    func browser(_ browser: CraBrowser, didChangeMediaSessionState state: CraMediaSessionState, controllable: Bool) {
        lastState = state
        let mapped: PlayerCardSession.State
        switch state {
        case .inactive: mapped = .inactive
        case .active: mapped = .active
        case .ducking: mapped = .ducking
        case .suspended: mapped = .suspended
        }
        let change = card.update(mapped, controllable: controllable)
        if change != .none { changes.append(change) }
    }

    func browserDidChangeMediaSessionCall(_ browser: CraBrowser) { controlsChanged += 1 }

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {}
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {}
    func browserDidClose(_ browser: CraBrowser) {}
}
#endif
