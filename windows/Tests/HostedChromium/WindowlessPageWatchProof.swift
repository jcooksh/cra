#if CRA_VERIFY_WINDOWLESS_PAGE_WATCH
import CraCEF
@_exported import Dispatch
import Foundation

@MainActor
enum WindowlessPageWatchProof {
    static func prepareExtension(in root: URL) throws {
        let folder = root.appendingPathComponent("page-watch-extension", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let manifest = """
            {"name":"Cra Windowless Isolation Fixture","version":"1.0","manifest_version":3,
             "content_scripts":[{"matches":["http://127.0.0.1/page-watch-*"],
                                 "js":["marker.js"],"run_at":"document_end","all_frames":true}]}
            """
        try manifest.write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try #"document.title += " [extension]";"#.write(
            to: folder.appendingPathComponent("marker.js"), atomically: true, encoding: .utf8)
        CraCEFRuntime.setExtensionPaths([folder.path], profiles: "Default")
    }

    static func run(regular: CraBrowser, root: URL, first: URL, note: (String) -> Void) async -> String? {
        let initialBrowserCount = CraCEFRuntime.liveBrowserCount()
        func wait(_ ready: () -> Bool) async -> Bool {
            let deadline = Date().addingTimeInterval(7)
            while Date() < deadline {
                if ready() { return true }
                try? await Task.sleep(for: .milliseconds(30))
            }
            return false
        }
        func evaluate(_ expression: String, on page: CraBrowser) async -> String? {
            guard let params = try? JSONSerialization.data(withJSONObject: [
                "expression": expression, "returnByValue": true
            ]) else { return nil }
            return await withCheckedContinuation { done in
                page.sendDevToolsMethod("Runtime.evaluate", params: String(decoding: params, as: UTF8.self)) { result, error in
                    guard error == nil, let result,
                          let json = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] else {
                        done.resume(returning: nil)
                        return
                    }
                    done.resume(returning: (json["result"] as? [String: Any])?["value"] as? String)
                }
            }
        }
        let base = first.deletingLastPathComponent()
        regular.loadURL(base.appendingPathComponent("page-watch-cookie").absoluteString)
        guard await wait({ regular.currentTitle == "Cra test signed in [extension]" }) else {
            return "The visible matching page did not receive the test extension marker"
        }

        let readURL = base.appendingPathComponent("page-watch-read").absoluteString
        let page = CraBrowser(agentURL: readURL, profilePath: regular.profilePath)
        defer { page.close() }
        guard await wait({ page.isCreated && page.currentTitle == "Isolated Windows PageWatch" }),
              page.containerView.window == nil, page.isAudioMuted() else {
            return "The windowless Chromium page did not use the selected profile and mute policy"
        }
        let answer = await evaluate(PageWatchContent.script, on: page)
        guard let snapshot = PageWatchContent.page(answer), snapshot.status == 200, snapshot.url == readURL,
              snapshot.title == "Isolated Windows PageWatch", snapshot.text.contains("Fixture configuration update") else {
            return "The original PageWatch extraction did not read the authenticated document and status"
        }
        let canOpen = await evaluate("window.open('/page-watch-forbidden', '_blank') === null ? 'blocked' : 'opened'", on: page)
        guard canOpen == "blocked" else { return "A windowless page opened a popup" }
        let permission = await evaluate("""
            navigator.permissions.query({ name: 'geolocation' }).then(value => { document.title = value.state; });
            'started'
            """, on: page)
        guard permission == "started", await wait({ page.currentTitle == "denied" }) else {
            return "The windowless page did not receive a native permission denial"
        }
        _ = await evaluate("window.close(); 'closing'", on: page)
        guard await wait({ page.isClosed }), page.closedByPage else {
            return "The renderer closed the windowless page without the original closedByPage event"
        }
        note("PASS Original PageWatch read an authenticated HTTP 200 without a window or extension injection, refused a popup and permission, and observed script close")

        let forbidden = base.appendingPathComponent("page-watch-forbidden").absoluteString
        let blocked = await PageWatchPage.load(url: forbidden, profilePath: regular.profilePath)
        let request = root.appendingPathComponent("page-watch-forbidden.requested").path
        guard blocked?.url == forbidden, blocked?.text.isEmpty == true,
              !FileManager.default.fileExists(atPath: request) else {
            return "The original PageWatch request guard allowed the loopback document or failed to report the blocked URL"
        }
        guard await wait({ CraCEFRuntime.liveBrowserCount() == initialBrowserCount }) else {
            return "The refused PageWatch did not close its windowless page"
        }
        note("PASS Original PageWatch intercepted and refused a loopback document before the server saw it")

        let watch = Task { await PageWatchPage.load(url: forbidden, profilePath: regular.profilePath) }
        guard await wait({ CraCEFRuntime.liveBrowserCount() > initialBrowserCount }) else {
            watch.cancel()
            _ = await watch.value
            return "The original PageWatch did not create a page to cancel"
        }
        watch.cancel()
        let cancelled = await watch.value
        guard cancelled == nil, await wait({ CraCEFRuntime.liveBrowserCount() == initialBrowserCount }),
              !FileManager.default.fileExists(atPath: request) else {
            return "The original PageWatch cancellation left a live page or sent the refused request"
        }
        note("PASS Original PageWatch cancellation closed its live windowless Chromium page")

        // The isolated profile talks only to the loopback fixture, which
        // answers the reserved .example host and never forwards requests.
        guard let port = first.port else { return "The loopback fixture had no port" }
        let oldProxy = CraCEFRuntime.preference("proxy", forProfile: regular.profilePath)
        let proxy = #"{"mode":"fixed_servers","server":"127.0.0.1:\#(port)"}"#
        guard CraCEFRuntime.setPreference("proxy", json: proxy, forProfile: regular.profilePath) else {
            return "Could not set the disposable profile's fixture proxy"
        }
        defer {
            if let oldProxy {
                _ = CraCEFRuntime.setPreference("proxy", json: oldProxy, forProfile: regular.profilePath)
            } else {
                _ = CraCEFRuntime.resetPreference("proxy", forProfile: regular.profilePath)
            }
        }
        let publicURL = "http://cra-pagewatch.example/public"
        let watched = await PageWatchPage.load(url: publicURL, profilePath: regular.profilePath)
        guard watched?.url == publicURL, watched?.status == 200, watched?.title == "Cra watched release",
              watched?.text.contains("Release notice") == true else {
            return "The original PageWatch helper did not read the controlled eligible document"
        }
        let redirected = await PageWatchPage.load(url: "http://cra-pagewatch.example/redirect",
                                                  profilePath: regular.profilePath)
        guard redirected?.url == forbidden, redirected?.text.isEmpty == true,
              !FileManager.default.fileExists(atPath: request) else {
            return "The original PageWatch helper failed to intercept a redirect to loopback"
        }
        note("PASS Original PageWatch loaded an eligible HTTP 200 through the local fixture and stopped its restricted redirect")
        return nil
    }
}
#endif
