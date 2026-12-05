@_spi(WindowsDrawing) import AppKit
@_spi(WindowsDrawing) import CoreGraphics
import CraCEF
import Dispatch
import Foundation
import WinSDK
import ucrt

// The component has no application log session. Keep diagnostics emitted by
// the original startup and pointer registration visible through Foundation.
enum CraLog {
    static func note(_ message: String) { NSLog("Cra component: %@", message) }
}

// This entry point is only compiled into the component DLL. Cra's original
// WindowsBrowserEntry.swift and native launcher own the startup around it.
@MainActor
func runCraApplication(arguments: [String], launchURLs: [URL]) {
    let env = ProcessInfo.processInfo.environment
    guard let rootPath = env["CRA_HOSTED_COMPONENT_ROOT"], let profile = env["CRA_DATA_DIR"],
          let expectedVersion = env["CRA_HOSTED_COMPONENT_VERSION"],
          let first = launchURLs.first, launchURLs.count == 1, first.scheme == "http",
          first.host == "127.0.0.1", first.path == "/first", first.port != nil else { exit(2) }
    let root = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL
    guard URL(fileURLWithPath: profile, isDirectory: true).standardizedFileURL == root.appendingPathComponent("profile", isDirectory: true),
          arguments.dropFirst().map({ $0 }) == [first.absoluteString] else { exit(2) }
    let test = HostedChromiumTest(root: root, first: first, version: expectedVersion)
    test.start()
}

@MainActor
private final class HostedChromiumTest: CraBrowserDelegate {
    enum Phase { case first, screenshot, second, returning, sandbox, quitting }
    let root: URL
    let first: URL
    let second: URL
    let version: String
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    lazy var host = PlatformWindow(window: window)
    let outer = NSView(frame: .zero)
    let frame = NSView(frame: CGRect(x: 100, y: 100, width: 640, height: 360))
    var browser: CraBrowser?
    var phase = Phase.first
    var successfulURLs: Set<String> = []
    var deadline = Date().addingTimeInterval(60)
    var transcript: [String] = []
    var ready = false
    var stopped = false
    var quitting = false
    var failed = false

    init(root: URL, first: URL, version: String) {
        self.root = root
        self.first = first
        self.second = first.deletingLastPathComponent().appendingPathComponent("second")
        self.version = version
    }

    func start() {
        write(String(GetCurrentProcessId()), to: "browser.pid")
        note("PASS The production native launcher entered Cra's Swift startup")
        let cache = DataFolderPath.craChromiumDirectory
        guard CraCEFRuntime.initialize(withCachePath: cache.path, userAgentProduct: "",
                                      logPath: root.appendingPathComponent("chromium.log").path,
                                      locale: "en-US", useChromeStyle: false, useMockKeychain: false) else {
            note("FAIL The original Swift startup rejected the hosted engine or isolated profile")
            exit(3)
        }
        CraWindowsBrowserHost.whenStopping { [self] in
            stopped = true
            CraCEFRuntime.stopNativePages()
            host.close()
            note("PASS Chromium invoked its production stopping callback")
        }
        CraCEFRuntime.whenReady { [self] in
            ready = true
            guard ChromiumQuitCancel.install({ [weak self] _ in self?.fail("Chromium refused the normal quit") }) else {
                note("FAIL The original quit bridge could not register")
                exit(4)
            }
            guard CraCEFRuntime.chromiumVersion() == version, let engine = CraWindowsBrowserHost.chromeModule,
                  CraCEFRuntime.configureNativePages(chromeModule: engine, profileRoot: cache.path) else {
                fail("The pinned Chromium version or its required hosted exports did not match")
                return
            }
            note("PASS Chromium \(version) entered through the production launcher and sandbox-broker startup")
            window.contentView = outer
            outer.addSubview(frame)
            let page = CraBrowser(frame: frame.bounds, url: first.absoluteString, delegate: self)
            browser = page
            frame.addSubview(page.containerView)
            page.containerView.autoresizingMask = [.width, .height]
            guard host.open(title: "Cra hosted Chromium component verification", maximized: true) else {
                fail("Windows could not open the component fixture window")
                return
            }
            tick()
        }
        CraCEFRuntime.runMessageLoop()
        if failed || !ready || !stopped || !quitting || phase != .quitting {
            note("FAIL The production Chromium loop returned before completing the test")
            exit(5)
        }
        note("PASS The native Chromium loop returned through Cra's production entry point")
        note("PASS framework integration finished")
    }

    private func tick() {
        guard !quitting else { return }
        guard Date() < deadline else { fail("Timed out waiting for \(phase) after \(browser?.currentURL ?? "no page")"); return }
        guard let browser else { fail("CraBrowser was not created"); return }
        switch phase {
        case .first:
            if browser.currentTitle == "Cra DOM first", successfulURLs.contains(first.absoluteString), let child = viewport() {
                note("PASS HTTP 200 and live DOM title arrived from the loopback page")
                note("PASS Chromium's child HWND is nested at the AppKit viewport on the primary foreground window\n\(child)")
                #if CRA_VERIFY_HOSTED_PREFERENCES
                guard verifyProfilePreferences() else { return }
                #endif
                phase = .screenshot
                browser.sendDevToolsMethod("Page.captureScreenshot", params: #"{"format":"png","fromSurface":true,"captureBeyondViewport":false}"#) {
                    [weak self] result, error in self?.receivedPixels(result, error: error)
                }
            }
        case .second:
            if browser.currentTitle == "Cra DOM second", browser.currentURL == second.absoluteString,
               successfulURLs.contains(second.absoluteString), browser.canGoBack {
                note("PASS A second live navigation committed in the same CraBrowser")
                phase = .returning
                browser.goBack()
            }
        case .returning:
            if browser.currentTitle == "Cra DOM first", browser.currentURL == first.absoluteString, browser.canGoForward {
                note("PASS Chromium navigated back through its live page history")
                phase = .sandbox
                write("ready", to: "sandbox.request")
            }
        case .sandbox:
            if (try? String(contentsOf: root.appendingPathComponent("sandbox.pass"), encoding: .utf8)) == "verified" {
                note("PASS The owned renderer had a restricted or AppContainer low-integrity token")
                phase = .quitting
                quit()
            }
        case .screenshot, .quitting: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.tick() }
    }

    #if CRA_VERIFY_HOSTED_PREFERENCES
    private func verifyProfilePreferences() -> Bool {
        let key = SpellCheck.pref
        guard let initial = CraCEFRuntime.preference(key, forProfile: nil), initial == "true" || initial == "false" else {
            fail("The active default profile did not expose the original spell check preference")
            return false
        }
        let changed = SpellCheck.json(on: !SpellCheck.isOn(prefJSON: initial))
        guard CraCEFRuntime.setPreference(key, json: changed, forProfile: nil),
              CraCEFRuntime.preference(key, forProfile: nil) == changed else {
            fail("The native default profile did not retain the changed boolean preference")
            return false
        }
        let unknown = "browser.cra_unregistered_fixture_preference"
        let missing = DataFolderPath.craChromiumDirectory.appendingPathComponent("CraFixtureMissingProfile").path
        guard !CraCEFRuntime.setPreference(key, json: #""wrong type""#, forProfile: nil),
              CraCEFRuntime.preference(key, forProfile: nil) == changed,
              CraCEFRuntime.preference(unknown, forProfile: nil) == nil,
              !CraCEFRuntime.setPreference(unknown, json: changed, forProfile: nil),
              CraCEFRuntime.preference(key, forProfile: missing) == nil,
              !CraCEFRuntime.setPreference(key, json: changed, forProfile: missing),
              !CraCEFRuntime.resetPreference(key, forProfile: missing),
              !FileManager.default.fileExists(atPath: missing) else {
            fail("The native preference bridge accepted an invalid type, key or unloaded profile")
            return false
        }
        guard CraCEFRuntime.resetPreference(key, forProfile: nil),
              CraCEFRuntime.preference(key, forProfile: nil) == initial else {
            fail("Reset did not restore the registered Chromium default")
            return false
        }
        note("PASS Chromium's isolated default profile read, changed and reset spell check, and rejected invalid preference requests")
        return true
    }
    #endif

    private func receivedPixels(_ result: String?, error: String?) {
        guard phase == .screenshot, !quitting else { return }
        guard let result, let json = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let encoded = json["data"] as? String, let png = Data(base64Encoded: encoded),
              let raster = NSImage(data: png)?.windowsBitmap, raster.width >= 200, raster.height >= 120 else {
            fail("Page.captureScreenshot did not return a decoded viewport PNG: \(error ?? "invalid data")")
            return
        }
        func bgra(_ x: Int, _ y: Int) -> [Int] {
            let offset = (y * raster.width + x) * 4
            return raster.windowsBGRA[offset..<(offset + 4)].map(Int.init)
        }
        let red = bgra(raster.width / 4, raster.height / 2)
        let blue = bgra(raster.width * 3 / 4, raster.height / 2)
        guard red[2] > 180, red[0] < 70, red[3] == 255, blue[0] > 180, blue[2] < 70, blue[3] == 255 else {
            fail("The captured image did not contain the expected red DOM panel and blue page background")
            return
        }
        do { try png.write(to: root.appendingPathComponent("page.png"), options: .atomic) }
        catch { fail("Could not preserve the Chromium screenshot"); return }
        note("PASS Page.captureScreenshot returned \(raster.width)x\(raster.height) pixels from both DOM colors")
        phase = .second
        browser?.loadURL(second.absoluteString)
    }

    private func viewport() -> String? {
        guard let handle = host.handle else { return nil }
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        let primary = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY))
        guard GetForegroundWindow() == hwnd, IsZoomed(hwnd),
              MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONEAREST)) == primary else { return nil }
        var origin = POINT(x: 0, y: 0)
        guard ClientToScreen(hwnd, &origin) else { return nil }
        var child = GetWindow(hwnd, UINT(GW_CHILD))
        while let current = child {
            var name = [WCHAR](repeating: 0, count: 128)
            let length = GetClassNameW(current, &name, Int32(name.count))
            var rect = RECT()
            let scale = window.backingScaleFactor
            let x = origin.x + Int32((frame.frame.minX * scale).rounded())
            let y = origin.y + Int32(((window.frame.height - frame.frame.maxY) * scale).rounded())
            if length > 0, String(decoding: name.prefix(Int(length)), as: UTF16.self).hasPrefix("Chrome_WidgetWin_"),
               GetParent(current) == hwnd, IsWindowVisible(current), GetWindowRect(current, &rect),
               abs(rect.left - x) <= 2, abs(rect.top - y) <= 2,
               abs(rect.right - rect.left - Int32((frame.frame.width * scale).rounded())) <= 2,
               abs(rect.bottom - rect.top - Int32((frame.frame.height * scale).rounded())) <= 2 {
                return "Viewport client-relative origin \(rect.left - origin.x),\(rect.top - origin.y)"
            }
            child = GetWindow(current, UINT(GW_HWNDNEXT))
        }
        return nil
    }

    private func quit() {
        guard !quitting else { return }
        quitting = true
        NSApplication.shared.terminate(nil)
    }

    private func fail(_ reason: String) {
        failed = true
        note("FAIL \(reason)")
        quit()
    }

    private func note(_ message: String) {
        transcript.append(message)
        write(transcript.joined(separator: "\n") + "\n", to: "component.log")
    }

    private func write(_ message: String, to file: String) {
        try! message.write(to: root.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        if statusCode == 200 { successfulURLs.insert(url) }
    }

    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int) {
        if url == first.absoluteString || url == second.absoluteString { fail("Loopback page failed to load (\(errorCode))") }
    }

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {}
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {}
    func browserDidClose(_ browser: CraBrowser) {}
}
