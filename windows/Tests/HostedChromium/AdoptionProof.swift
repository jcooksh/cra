import AppKit
import CraCEF
import Foundation

/// Isolated loopback fixture. The extension mutates the IDs returned by
/// Chromium itself; opening a substitute WebContents would fail the check.
@MainActor
final class HostedAdoptionProof {
    private let first: URL
    private var adopted: [String: CraBrowser] = [:]
    private var sources: [String: CraBrowser] = [:]
    private weak var delegate: CraBrowserDelegate?
    private weak var original: CraBrowser?
    private weak var viewport: NSView?
    private var error: String?

    init(first: URL) { self.first = first }

    func prepareExtension(in root: URL) throws {
        let folder = root.appendingPathComponent("adoption-extension", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let manifest = """
        {"manifest_version":3,"name":"Cra isolated adoption fixture","version":"1","permissions":["tabs"],
         "background":{"service_worker":"worker.js"},
         "content_scripts":[{"matches":["http://127.0.0.1/*"],"js":["content.js"]}]}
        """
        let content = """
        if (location.pathname === "/first") {
          document.documentElement.setAttribute("data-cra-adoption-content", "ready");
          const observer = new MutationObserver(() => {
            if (document.documentElement.getAttribute("data-cra-check-adoption") !== "yes") return;
            observer.disconnect();
            chrome.runtime.sendMessage("Cra isolated AppKit adoption", response => {
              const detail = chrome.runtime.lastError?.message ?? response ?? "worker did not reply";
              document.documentElement.setAttribute("data-cra-adoption-reply", String(detail));
            });
          });
          observer.observe(document.documentElement, {attributes: true});
        }
        """
        guard let scheme = first.scheme, let port = first.port else { throw URLError(.badURL) }
        let origin = "\(scheme)://127.0.0.1:\(port)"
        let worker = """
        chrome.runtime.onMessage.addListener((message, sender, reply) => {
          const address = new URL(sender.url);
          if (message !== "Cra isolated AppKit adoption" || address.origin !== "\(origin)"
                || address.pathname !== "/first") return false;
          if (!sender.tab) { reply("Chrome did not identify the sending tab"); return false; }
          (async () => {
            const url = (path) => new URL(path, address).href;
            const tab = await chrome.tabs.create({windowId: sender.tab.windowId, active: false, url: url("/adopt-tab")});
            const active = await chrome.tabs.query({windowId: sender.tab.windowId, active: true});
            if (active.length !== 1 || active[0].id !== sender.tab.id) {
              throw Error("Chrome's active tab stopped following the original foreground Cra page");
            }
            const win = await chrome.windows.create({type: "normal", focused: false, url: url("/adopt-stray")});
            const tabs = await chrome.tabs.query({windowId: win.id});
            if (tabs.length !== 1 || tab.active) {
              throw Error("background tab active=" + tab.active + "; stray window tab count=" + tabs.length);
            }
            const stray = tabs[0];
            for (const [item, expected] of [[tab, "/adopt-tab"], [stray, "/adopt-stray"]]) {
              for (let i = 0; i < 40; ++i) {
                const observed = await chrome.tabs.get(item.id);
                if (observed.url === url(expected) && observed.status === "complete") break;
                await new Promise(resolve => setTimeout(resolve, 50));
              }
            }
            await chrome.tabs.update(tab.id, {url: url("/adopt-tab-final")});
            await chrome.tabs.update(stray.id, {url: url("/adopt-stray-final")});
            reply(true);
          })().catch(error => reply(String(error)));
          return true;
        });
        """
        for (name, source) in [("manifest.json", manifest), ("content.js", content), ("worker.js", worker)] {
            try source.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        CraCEFRuntime.setExtensionPaths([folder.path], profiles: "Default")
    }

    func install(original: CraBrowser, delegate: CraBrowserDelegate, viewport: NSView) -> Bool {
        self.original = original
        self.delegate = delegate
        self.viewport = viewport
        let acceptsExtension = CraCEFRuntime.setExtensionTabHandler { [weak self] url, profile, background, opener in
            guard let self else { return nil }
            guard profile == "Default", background, opener === self.original else {
                self.error = "Extension tab dropped its original background, profile or opener placement"
                return nil
            }
            return self.adopt(url, path: "/adopt-tab", incognito: false, profilePath: nil)
        }
        let acceptsStray = CraCEFRuntime.setStrayPageHandler { [weak self] url, profile, _, _ in
            guard let self, profile == "Default" else { return nil }
            return self.adopt(url, path: "/adopt-stray", incognito: false, profilePath: nil)
        }
        return acceptsExtension && acceptsStray
    }

    func popup(source: CraBrowser, url: String, inBackground: Bool) -> CraBrowser? {
        guard !inBackground, let address = URL(string: url), sources[address.path] === source else {
            error = "A Chromium popup was delivered without its foreground disposition or real opener: \(url)"
            return nil
        }
        return adopt(url, path: address.path, incognito: source.isIncognito, profilePath: source.profilePath)
    }

    private func adopt(_ url: String, path: String, incognito: Bool, profilePath: String?) -> CraBrowser? {
        guard let viewport, url == address(path), adopted[path] == nil else {
            error = "Unexpected or duplicate Chromium adoption: \(url)"
            return nil
        }
        let owner = CraBrowser(frame: viewport.bounds, url: nil, delegate: delegate,
                               incognito: incognito, profilePath: profilePath)
        adopted[path] = owner
        return owner
    }

    func check(note: (String) -> Void, clickPopup: () -> Bool) async -> String? {
        guard let original, let viewport else { return "Missing initial Cra browser" }
        original.setFocused(true)
        guard await evaluate(original, "document.documentElement.setAttribute('data-cra-check-adoption','yes'); true") else {
            return "Could not trigger the local extension in the original Cra page"
        }
        let extensionVerified = await until {
            self.loaded("/adopt-tab") && self.loaded("/adopt-stray") &&
                self.adopted["/adopt-tab"]?.currentURL == self.address("/adopt-tab-final") &&
                self.adopted["/adopt-stray"]?.currentURL == self.address("/adopt-stray-final")
        }
        let extensionError: String?
        if extensionVerified {
            extensionError = nil
            note("PASS The original extension tab and hidden normal window retained the Chromium tab IDs across a second real navigation")
        } else {
            let status = await evaluateValue(original, """
                [document.documentElement.getAttribute('data-cra-adoption-content'),
                 document.documentElement.getAttribute('data-cra-adoption-reply')]
                """)
            extensionError = error ?? "Extension could not update the Chromium tab IDs after AppKit adoption: \(adopted.mapValues(\.currentURL)); content status \(String(describing: status))"
            if let extensionError { note("Observation: \(extensionError)") }
            error = nil
        }

        let profile = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1", isDirectory: true).path
        for (path, expectedPath, incognito) in [
            ("/adopt-regular-popup", nil as String?, false),
            ("/adopt-named-popup", profile, false),
            ("/adopt-private-popup", profile, true)
        ] {
            let source = expectedPath == nil ? original :
                CraBrowser(frame: viewport.bounds, url: first.absoluteString, delegate: delegate,
                           incognito: incognito, profilePath: expectedPath)
            sources[path] = source
            if source !== original {
                original.containerView.removeFromSuperview()
                viewport.addSubview(source.containerView)
                source.containerView.autoresizingMask = [.width, .height]
            }
            let sourceButton = """
            (() => {
              const button = document.createElement('button');
              button.textContent = 'Open popup';
              button.style.cssText = 'position:fixed;z-index:100;left:75%;top:53%;width:20%;height:14%';
              button.addEventListener('click', event => {
                const opened = window.open('\(address(path))', '_blank');
                document.documentElement.setAttribute('data-cra-popup-status',
                    [event.isTrusted, navigator.userActivation.isActive, opened !== null].join(','));
              }, {once: true});
              document.body.append(button);
              return true;
            })()
            """
            guard await until({ source.hasCommittedLoad && !source.isLoading }),
                  await evaluate(source, sourceButton) else { return "Popup opener did not load its click target at \(path)" }
            guard await until({
                source.setFocused(true)
                return clickPopup()
            }),
                  await until({ self.loaded(path) }), let accepted = adopted[path],
                  accepted.isIncognito == incognito, accepted.profilePath == expectedPath else {
                let status = await evaluateValue(source, "document.documentElement.getAttribute('data-cra-popup-status')")
                return error ?? "Popup did not retain its original source, named profile and off-the-record identity at \(path); DOM click (trusted, activation pending after open, window proxy): \(String(describing: status))"
            }
            note("PASS Real Chromium popup kept its opener and profile (private=\(incognito), named=\(expectedPath != nil))")
            accepted.close()
            if source !== original {
                source.containerView.removeFromSuperview()
                viewport.addSubview(original.containerView)
                source.close()
                guard await until({ source.isClosed }) else { return "Popup opener did not close normally" }
            }
            guard await until({ accepted.isClosed }) else { return "Adopted popup did not close through Chromium" }
        }
        for page in adopted.values { page.close() }
        guard await until({ self.adopted.values.allSatisfy(\.isClosed) && CraCEFRuntime.liveBrowserCount() == 1 }) else {
            return "Adopted pages remained live after orderly close"
        }
        note("PASS Chromium closed every adopted page without closing the original hosting page")
        return error ?? extensionError
    }

    private func loaded(_ path: String) -> Bool {
        adopted[path].map { $0.isCreated && $0.hasCommittedLoad && !$0.isLoading } == true
    }

    private func address(_ path: String) -> String {
        URL(string: path, relativeTo: first)!.absoluteURL.absoluteString
    }

    private func evaluate(_ browser: CraBrowser, _ expression: String) async -> Bool {
        await evaluateValue(browser, expression) as? Bool == true
    }

    private func evaluateValue(_ browser: CraBrowser, _ expression: String) async -> Any? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { return nil }
        return await withCheckedContinuation { reply in
            browser.evaluate(inIsolatedWorld: "cra", params: params) { result, error in
                guard error == nil, let result,
                      let json = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
                      let remoteObject = json["result"] as? [String: Any] else {
                    reply.resume(returning: nil)
                    return
                }
                reply.resume(returning: remoteObject["value"])
            }
        }
    }

    private func until(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<140 {
            if error != nil { return false }
            if predicate() { return true }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        return false
    }
}
