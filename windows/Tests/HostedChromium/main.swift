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
    #if CRA_INSTALLED_UPGRADE
    static func fault(_ message: String) { note("fault: \(message)") }
    #endif
}

// This entry point is only compiled into the component DLL. Cra's original
// WindowsBrowserEntry.swift and native launcher own the startup around it.
@MainActor
func runCraApplication(arguments: [String], launchURLs: [URL]) {
    let env = ProcessInfo.processInfo.environment
    guard let rootPath = env["CRA_HOSTED_COMPONENT_ROOT"], let profile = env["CRA_DATA_DIR"],
          let expectedVersion = env["CRA_HOSTED_COMPONENT_VERSION"] else { exit(2) }
    let root = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL
    guard URL(fileURLWithPath: profile, isDirectory: true).standardizedFileURL == root.appendingPathComponent("profile", isDirectory: true) else { exit(2) }
    #if CRA_INSTALLED_UPGRADE
    guard let upgrade = InstalledUpgrade(shared: root, urls: launchURLs, arguments: arguments) else { exit(2) }
    let test = HostedChromiumTest(root: upgrade.root, first: upgrade.url, version: expectedVersion)
    test.upgrade = upgrade
    #else
    guard let first = launchURLs.first, launchURLs.count == 1, first.scheme == "http",
          first.host == "127.0.0.1", first.port != nil, arguments.dropFirst().map({ $0 }) == [first.absoluteString] else { exit(2) }
    if first.path == "/external", env["CRA_HOSTED_RELAUNCH_CHECK"] == "1" {
        let cache = DataFolderPath.craChromiumDirectory
        guard CraCEFRuntime.initialize(withCachePath: cache.path, userAgentProduct: "",
                                       logPath: root.appendingPathComponent("external.log").path,
                                       locale: "en-US", useChromeStyle: false, useMockKeychain: false) else { exit(3) }
        CraCEFRuntime.runMessageLoop()
        guard CraCEFRuntime.anotherInstanceWasNotified() else { exit(6) }
        try! String(GetCurrentProcessId()).write(to: root.appendingPathComponent("secondary.pid"),
                                                 atomically: true, encoding: .utf8)
        exit(0)
    }
    guard first.path == "/first" else { exit(2) }
    let test = HostedChromiumTest(root: root, first: first, version: expectedVersion)
    #endif
    test.start()
}

@MainActor
private final class HostedChromiumTest: CraBrowserDelegate, NSWindowDelegate {
    enum Phase { case first, privacy, incognitoSession, finding, screenshot, second, returning, sandbox, fetching, fullscreen, linkMenu, tabMenu, history, websiteRules, installedWebApps, translation, appearance, pageBackground, blockedPopups, videoPictureInPicture, extensionSettings, editing, commands, pageScript, zoom, printing, devTools, browserDiagnostics, mediaSession, windowlessWatch, adoption, relaunch, updating, quitting }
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
    private var profileRequest: OpaquePointer?
    private var receivedProfile = false
    private var profileLoadCompleted = false
    private var checkRelaunch: Bool { ProcessInfo.processInfo.environment["CRA_HOSTED_RELAUNCH_CHECK"] == "1" }
    private var checkNamedProfile: Bool { ProcessInfo.processInfo.environment["CRA_HOSTED_PROFILE_LOAD_CHECK"] == "1" }
    private var checkPrivacy: Bool { ProcessInfo.processInfo.environment["CRA_HOSTED_PRIVACY_CHECK"] == "1" }
    private var privacyStep = "initial"
    #if CRA_VERIFY_HOSTED_PREFERENCES
    private enum DNSPhase { case start, registered, changed, restoring, complete }
    private var dnsPhase = DNSPhase.start
    private var dnsReports: [SecureDNSPrefs] = []
    private var originalDNS: SecureDNSPrefs?
    #endif
    private var initialCanvas = ""
    private var protectedCanvas = ""
    private enum FindStep { case first, next, previous, quote, missing }
    private var findStep = FindStep.first
    private var findID = Foundation.UUID()
    private var firstMatch = 0
    private var fullscreenEvents: [Bool] = []
    private var fullscreenNotices: [CraExclusiveAccessNotice] = []
    private var fullscreenClickSent = false
    private var fullscreenExitRequested = false
    private var fullscreenVerified = false
    private var checkNestedWindowFullscreen: Bool { ProcessInfo.processInfo.environment["CRA_HOSTED_NESTED_FULLSCREEN_CHECK"] == "1" }
    private var windowFrameBeforeFullscreen: CGRect?
    private var windowFullscreenSurvivedPageExit = false
    private var linkMenuStarted = false
    private var linkMenuVerified = false
    private var historyVerified = false
    private var websiteRulesVerified = false
    private var installedWebAppsVerified = false
    private var tabMenuCount = 0
    private var tabMenuShowing = false
    private var editingVerified = false
    private var commandsVerified = false
    private var zoomVerified = false
    private var printingVerified = false
    private var devToolsVerified = false
    private var browserDiagnosticsVerified = false
    #if CRA_VERIFY_MEDIA_SESSION
    private var mediaSessionVerified = false
    #endif
    #if CRA_VERIFY_WINDOWLESS_PAGE_WATCH
    private var windowlessWatchVerified = false
    #endif
    private var devToolsOpened: Set<ObjectIdentifier> = []
    private var devToolsClosed: Set<ObjectIdentifier> = []
    private var zoomLabels: [String] = []
    private var incognitoSessionVerified = false
    private var pageScriptVerified = false
    private var scriptChangedWrongDocument = false
    private var reportedUserMedia = false
    private var appearanceVerified = false
    #if !CRA_INSTALLED_UPGRADE
    private var videoPictureInPictureVerified = false
    #endif
    #if !CRA_INSTALLED_UPGRADE
    private var blockedPopupsVerified = false
    private var popupProof: HostedPopupSiteProof?
    #endif
    #if CRA_VERIFY_PAGE_BACKGROUND
    private var pageBackgroundVerified = false
    private var pageBackgroundProof: HostedPageBackgroundProof?
    #endif
    private var changedAppearance: [Int] = []
    private var checkAppearance: Bool { ProcessInfo.processInfo.environment["CRA_HOSTED_APPEARANCE_CHECK"] == "1" }
    #if !CRA_INSTALLED_UPGRADE
    private var extensionSettingsProof: HostedExtensionSettingsProof?
    private var extensionSettingsVerified = false
    private var adoptionProof: HostedAdoptionProof?
    private var adoptionVerified = false
    private var translationStateVerified = false
    private var translationMenuStarted = false
    private var translationVerified = false
    private var sawFrenchTranslationState = false
    private var translationURL: URL { first.deletingLastPathComponent().appendingPathComponent("translation") }
    #endif
    #if CRA_INSTALLED_UPGRADE
    var upgrade: InstalledUpgrade?
    var deadline = Date().addingTimeInterval(240)
    #else
    var deadline = Date().addingTimeInterval(60)
    #endif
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

    #if !CRA_INSTALLED_UPGRADE
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground: Bool) -> CraBrowser? {
        adoptionProof?.popup(source: browser, url: url, inBackground: inBackground)
    }
    #endif

    func start() {
        #if CRA_VERIFY_WINDOWLESS_PAGE_WATCH
        if ProcessInfo.processInfo.environment["CRA_HOSTED_WINDOWLESS_WATCH_CHECK"] == "1" {
            do { try WindowlessPageWatchProof.prepareExtension(in: root) }
            catch { note("FAIL Could not stage the isolated windowless content-script fixture: \(error)"); exit(2) }
        }
        #endif
        #if CRA_INSTALLED_UPGRADE
        guard let upgrade else { exit(2) }
        upgrade.initialize(quit: { [weak self] in self?.finishUpgrade() }, fail: { [weak self] in self?.fail($0) })
        #endif
        #if !CRA_INSTALLED_UPGRADE
        if ProcessInfo.processInfo.environment["CRA_HOSTED_EXTENSION_SETTINGS_CHECK"] == "1" {
            let proof = HostedExtensionSettingsProof()
            do { try proof.prepare(in: root) }
            catch { note("FAIL Could not stage the isolated extension settings fixture: \(error)"); exit(2) }
            extensionSettingsProof = proof
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_ADOPTION_CHECK"] == "1" {
            let proof = HostedAdoptionProof(first: first)
            do { try proof.prepareExtension(in: root) }
            catch { note("FAIL Could not stage the isolated adoption extension: \(error)"); exit(2) }
            adoptionProof = proof
        }
        #endif
        write(String(GetCurrentProcessId()), to: "browser.pid")
        if checkAppearance {
            CraCEFRuntime.setWebsiteAppearance(1)
            CraCEFRuntime.setWebsiteAppearanceChangeHandler { [weak self] in self?.changedAppearance.append($0) }
        }
        if checkPrivacy {
            // Exercise choices made before the original Swift engine-ready callback.
            CraCEFRuntime.setHttpsOnlyModeEnabled(true)
            CraCEFRuntime.setFingerprintingProtectionEnabled(true)
        }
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
            var stoppedDiagnostics = 0
            if browserDiagnosticsVerified {
                CraCEFRuntime.sendBrowserDevToolsMethod("SystemInfo.getInfo", params: "{}") { result, error in
                    if result == nil, error == "Browser diagnostics stopped with Chromium" {
                        stoppedDiagnostics += 1
                    }
                }
            }
            CraCEFRuntime.stopNativePages()
            if browserDiagnosticsVerified {
                if stoppedDiagnostics == 1, !CraCEFRuntime.hasBrowserDevTools() {
                    note("PASS Chromium shutdown cancelled pending browser diagnostics once")
                } else {
                    fail("Browser diagnostics could not cancel a pending request during shutdown")
                }
            }
            host.close()
            note("PASS Chromium invoked its production stopping callback")
        }
        CraCEFRuntime.whenReady { [self] in
            ready = true
            guard ChromiumQuitCancel.install({ [weak self] _ in self?.fail("Chromium refused the normal quit") }) else {
                note("FAIL The original quit bridge could not register")
                exit(4)
            }
            let locales = EngineFramework.localizations
            let selectedLocale = ChromiumLocale.pick(available: locales, preferredLanguages: ["en-US"])
            let label = EngineVersion.label(chromium: CraCEFRuntime.chromiumVersion(), cef: CraCEFRuntime.cefVersion())
            guard EngineFramework.isChromiumEngine, EngineFramework.binaryURL?.lastPathComponent.lowercased() == "chrome.dll",
                  locales.contains("en-US"), selectedLocale == "en-US",
                  label == "Chromium " + version,
                  CraCEFRuntime.liveBrowserCount() == 0 else {
                fail("Engine module=\(EngineFramework.binaryURL?.path ?? "missing") locales=\(locales.count) en-US=\(locales.contains("en-US")) selected=\(selectedLocale ?? "nil") label=\(label) open=\(CraCEFRuntime.liveBrowserCount())")
                return
            }
            note("PASS Original engine selection resolved the loaded Chromium DLL, installed locales and About version")
            let nativePageBase = CraBrowser()
            guard CraCEFRuntime.liveBrowserCount() == 0 else {
                fail("Constructing a native page base counted a Chromium browser")
                return
            }
            nativePageBase.close()
            guard nativePageBase.isClosed, CraCEFRuntime.liveBrowserCount() == 0 else {
                fail("Closing a native page base changed Chromium's quit accounting")
                return
            }
            guard CraCEFRuntime.chromiumVersion() == version, let engine = CraWindowsBrowserHost.chromeModule,
                  CraCEFRuntime.configureNativePages(chromeModule: engine, profileRoot: cache.path) else {
                fail("The pinned Chromium version or its required hosted exports did not match")
                return
            }
            note("PASS Chromium \(version) entered through the production launcher and sandbox-broker startup")
            if checkNamedProfile && !startProfileLoadCheck(engine: engine) { return }
            window.contentView = outer
            outer.addSubview(frame)
            let page = CraBrowser(frame: frame.bounds, url: first.absoluteString, delegate: self)
            browser = page
            #if !CRA_INSTALLED_UPGRADE
            if let adoptionProof {
                guard adoptionProof.install(original: page, delegate: self, viewport: frame) else {
                    fail("The linked Chromium engine rejected original Swift tab adoption callbacks")
                    return
                }
                note("PASS Chromium accepted the original Swift tab adoption handlers")
            }
            #endif
            let popup = CraBrowser(frame: .zero, url: nil, delegate: nil)
            guard CraCEFRuntime.liveBrowserCount() == 2 else { fail("Waiting popup and live page were not counted"); return }
            popup.close()
            popup.close()
            guard CraCEFRuntime.liveBrowserCount() == 1 else { fail("Closing a popup twice changed the live page count"); return }
            if checkRelaunch {
                CraCEFRuntime.setRelaunchHandler { [weak self] urls in
                    guard let self else { return }
                    let expected = self.first.deletingLastPathComponent().appendingPathComponent("external").absoluteString
                    guard self.phase == .relaunch, urls == [expected] else {
                        self.fail("Unexpected second-launch delivery")
                        return
                    }
                    self.browser?.loadURL(expected)
                }
            }
            frame.addSubview(page.containerView)
            page.containerView.autoresizingMask = [.width, .height]
            guard host.open(title: "Cra hosted Chromium component verification", maximized: true) else {
                fail("Windows could not open the component fixture window")
                return
            }
            tick()
        }
        CraCEFRuntime.runMessageLoop()
        if failed || !ready || !stopped || !quitting || phase != .quitting || CraCEFRuntime.liveBrowserCount() != 0 {
            note("FAIL The production Chromium loop returned before completing the test")
            exit(5)
        }
        note("PASS The native Chromium loop returned through Cra's production entry point")
        #if CRA_INSTALLED_UPGRADE
        guard upgrade.complete(note: note) else {
            note("FAIL The verified update did not queue through the original Windows lifecycle")
            exit(6)
        }
        #endif
        note("PASS framework integration finished")
    }

    private func tick() {
        guard !quitting else { return }
        guard Date() < deadline else {
            let details = phase == .fullscreen
                ? " (title \(browser?.currentTitle ?? ""), gesture sent \(fullscreenClickSent), viewport \(viewport(requireGeometry: false) != nil), events \(fullscreenEvents), notices \(fullscreenNotices))"
                : ""
            fail("Timed out waiting for \(phase) after \(browser?.currentURL ?? "no page")" + details)
            return
        }
        guard let browser else { fail("CraBrowser was not created"); return }
        switch phase {
        case .first:
            if browser.currentTitle == "Cra DOM first", successfulURLs.contains(first.absoluteString), let child = viewport() {
                note("PASS HTTP 200 and live DOM title arrived from the loopback page")
                note("PASS Chromium's child HWND is nested at the AppKit viewport on the primary foreground window\n\(child.detail)")
                #if CRA_VERIFY_HOSTED_PREFERENCES
                if ProcessInfo.processInfo.environment["CRA_HOSTED_DNS_CHECK"] == "1", !verifySecureDNS() { break }
                guard verifyProfilePreferences() else { return }
                #endif
                if checkPrivacy && privacyStep != "complete" {
                    if receivedProfile && profileLoadCompleted {
                        guard verifyPrivacy(enabled: true) else { return }
                        setPrivacy(false)
                        phase = .privacy
                        navigatePrivacy(browser)
                    }
                } else if ProcessInfo.processInfo.environment["CRA_HOSTED_FIND_CHECK"] == "1" {
                    phase = .finding
                    browser.findText("WindowNeedle", forward: true, matchCase: false, findNext: false, generation: findID, quote: false)
                } else {
                    capture(browser)
                }
            }
        case .privacy:
            let url = privacyURL.absoluteString
            guard browser.currentURL == url, successfulURLs.contains(url), browser.currentTitle.hasPrefix("Cra canvas ") else { break }
            let digest = browser.currentTitle
            switch privacyStep {
            case "initial":
                initialCanvas = digest
                setPrivacy(true)
                guard verifyPrivacy(enabled: true) else { return }
                privacyStep = "protected"
            case "protected":
                guard digest != initialCanvas else { fail("Blink canvas readback did not change when protection was enabled"); return }
                protectedCanvas = digest
                privacyStep = "repeat"
            case "repeat":
                guard digest == protectedCanvas else { fail("Protected readback changed within one site and profile"); return }
                setPrivacy(false)
                guard verifyPrivacy(enabled: false) else { return }
                privacyStep = "restored"
            case "restored":
                guard digest == initialCanvas else { fail("Disabling protection did not restore the original readback"); return }
                note("PASS The same Blink fingerprinting patch as Mac changed canvas readback and restored it; both profiles used Cra's HTTPS-First choice")
                privacyStep = "complete"
                phase = .first
                browser.loadURL(first.absoluteString)
            default: fail("Unexpected privacy step"); return
            }
            if phase == .privacy { navigatePrivacy(browser) }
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
            if checkNamedProfile && !(receivedProfile && profileLoadCompleted) { break }
            if (try? String(contentsOf: root.appendingPathComponent("sandbox.pass"), encoding: .utf8)) == "verified" {
                note("PASS The owned renderer had a restricted or AppContainer low-integrity token")
                if let tls = ProcessInfo.processInfo.environment["CRA_HOSTED_PLUGIN_TLS_URL"] {
                    phase = .fetching
                    Task { await verifyPluginFetches(tls: tls) }
                } else {
                    completeChecks()
                }
            }
        case .fullscreen:
            verifyFullscreen(browser)
        case .linkMenu:
            showLinkMenu(browser)
        case .tabMenu:
            #if !CRA_INSTALLED_UPGRADE
            showTabMenu()
            #endif
        case .translation:
            #if CRA_INSTALLED_UPGRADE
            break
            #else
            verifyTranslation(browser)
            #endif
        case .relaunch:
            let url = first.deletingLastPathComponent().appendingPathComponent("external").absoluteString
            let receipt = try? String(contentsOf: root.appendingPathComponent("secondary.pid"), encoding: .utf8)
            if let receipt, let pid = UInt32(receipt), pid != 0, pid != GetCurrentProcessId(),
               successfulURLs.contains(url), browser.currentURL == url, browser.currentTitle == "Cra DOM external" {
                note("PASS Second production launcher delivered its URL into the existing Swift browser process")
                phase = .quitting
                quit()
            }
        case .incognitoSession, .finding, .screenshot, .fetching, .appearance, .pageBackground, .blockedPopups, .videoPictureInPicture, .extensionSettings, .editing, .history, .websiteRules, .installedWebApps, .commands, .pageScript, .zoom, .printing, .devTools, .browserDiagnostics, .mediaSession, .windowlessWatch, .adoption, .updating, .quitting: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.tick() }
    }

    private func completeChecks() {
        if ProcessInfo.processInfo.environment["CRA_HOSTED_BROWSER_DIAGNOSTICS_CHECK"] == "1", !browserDiagnosticsVerified {
            phase = .browserDiagnostics
            Task { await verifyBrowserDiagnostics() }
            return
        }
        #if CRA_VERIFY_MEDIA_SESSION
        if ProcessInfo.processInfo.environment["CRA_HOSTED_MEDIA_SESSION_CHECK"] == "1", !mediaSessionVerified, let browser {
            phase = .mediaSession
            Task {
                if let failure = await HostedMediaSessionProof().run(
                    page: browser, first: first,
                    click: { self.clickFixture(x: 0.5, y: 0.5, right: false) }, note: note) {
                    fail(failure)
                    return
                }
                mediaSessionVerified = true
                completeChecks()
            }
            return
        }
        #endif
        #if CRA_VERIFY_WINDOWLESS_PAGE_WATCH
        if ProcessInfo.processInfo.environment["CRA_HOSTED_WINDOWLESS_WATCH_CHECK"] == "1", !windowlessWatchVerified, let browser {
            phase = .windowlessWatch
            Task {
                if let error = await WindowlessPageWatchProof.run(regular: browser, root: root, first: first, note: note) {
                    fail(error)
                    return
                }
                windowlessWatchVerified = true
                completeChecks()
            }
            return
        }
        #endif
        if ProcessInfo.processInfo.environment["CRA_HOSTED_DEVTOOLS_CHECK"] == "1", !devToolsVerified, let browser {
            phase = .devTools
            Task { await verifyDevTools(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_PRINT_CHECK"] == "1", !printingVerified, let browser {
            phase = .printing
            Task { await verifyPrinting(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_ZOOM_CHECK"] == "1", !zoomVerified, let browser {
            phase = .zoom
            Task { await verifyZoom(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_INCOGNITO_SESSION_CHECK"] == "1", !incognitoSessionVerified, let browser {
            phase = .incognitoSession
            Task { await verifyIncognitoSession(regular: browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_PAGE_SCRIPT_CHECK"] == "1", !pageScriptVerified, let browser {
            phase = .pageScript
            Task { await verifyPageScript(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_COMMAND_CHECK"] == "1", !commandsVerified, let browser {
            phase = .commands
            Task { await verifyChromeCommands(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_EDIT_CHECK"] == "1", !editingVerified, let browser {
            phase = .editing
            Task { await verifyEditing(browser) }
            return
        }
        if checkAppearance, !appearanceVerified, let browser {
            phase = .appearance
            Task { await verifyAppearance(browser) }
            return
        }
        #if CRA_VERIFY_PAGE_BACKGROUND
        if ProcessInfo.processInfo.environment["CRA_HOSTED_PAGE_BACKGROUND_CHECK"] == "1",
           !pageBackgroundVerified, let browser {
            phase = .pageBackground
            let proof = HostedPageBackgroundProof()
            pageBackgroundProof = proof
            Task {
                if let error = await proof.run(browser: browser, first: first, note: note) {
                    fail(error)
                    return
                }
                pageBackgroundProof = nil
                pageBackgroundVerified = true
                completeChecks()
            }
            return
        }
        #endif
        #if !CRA_INSTALLED_UPGRADE
        if ProcessInfo.processInfo.environment["CRA_HOSTED_BLOCKED_POPUPS_CHECK"] == "1",
           !blockedPopupsVerified, let browser {
            phase = .blockedPopups
            let proof = HostedPopupSiteProof()
            popupProof = proof
            Task {
                if let error = await proof.run(browser: browser, first: first, note: note) {
                    fail(error)
                    return
                }
                popupProof = nil
                blockedPopupsVerified = true
                completeChecks()
            }
            return
        }
        #endif
        #if !CRA_INSTALLED_UPGRADE
        if ProcessInfo.processInfo.environment["CRA_HOSTED_VIDEO_PIP_CHECK"] == "1",
           !videoPictureInPictureVerified, let browser {
            phase = .videoPictureInPicture
            Task {
                if let failure = await HostedVideoPictureInPictureProof.run(browser: browser, first: first, note: note) {
                    fail(failure)
                    return
                }
                videoPictureInPictureVerified = true
                completeChecks()
            }
            return
        }
        #endif
        if ProcessInfo.processInfo.environment["CRA_HOSTED_FULLSCREEN_CHECK"] == "1", !fullscreenVerified {
            phase = .fullscreen
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_LINK_MENU_CHECK"] == "1", !linkMenuVerified {
            phase = .linkMenu
            return
        }
        #if CRA_INSTALLED_UPGRADE
        phase = .updating
        upgrade?.activate(note: note, quit: finishUpgrade, fail: fail)
        #else
        if ProcessInfo.processInfo.environment["CRA_HOSTED_WEB_APPS_CHECK"] == "1", !installedWebAppsVerified {
            phase = .installedWebApps
            Task { await verifyInstalledWebApps() }
            return
        }
        if let extensionSettingsProof, !extensionSettingsVerified, let browser {
            phase = .extensionSettings
            Task {
                if let failure = await extensionSettingsProof.run(defaultPage: browser, first: first, note: note) {
                    fail(failure)
                    return
                }
                extensionSettingsVerified = true
                completeChecks()
            }
            return
        }
        if let adoptionProof, !adoptionVerified {
            phase = .adoption
            Task {
                if let error = await adoptionProof.check(note: note, clickPopup: { self.clickFixture(x: 0.85, y: 0.60, right: false) }) {
                    fail(error)
                    return
                }
                adoptionVerified = true
                completeChecks()
            }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_WEBSITE_RULES_CHECK"] == "1", !websiteRulesVerified, let browser {
            phase = .websiteRules
            Task { await verifyWebsiteRules(browser) }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_HISTORY_CHECK"] == "1", !historyVerified {
            phase = .history
            Task { await verifyHistory() }
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_TAB_MENU_CHECK"] == "1", tabMenuCount < 2 {
            phase = .tabMenu
            return
        }
        if ProcessInfo.processInfo.environment["CRA_HOSTED_TRANSLATION_CHECK"] == "1", !translationVerified {
            phase = .translation
            browser?.loadURL(translationURL.absoluteString)
            return
        }
        if checkRelaunch {
            phase = .relaunch
            write("ready", to: "relaunch.request")
        } else {
            phase = .quitting
            quit()
        }
        #endif
    }

    private func verifyBrowserDiagnostics() async {
        func send(_ method: String, params: String = "{}", session: String? = nil) async -> (String?, String?) {
            await withCheckedContinuation { continuation in
                CraCEFRuntime.sendBrowserDevToolsMethod(method, params: params, sessionID: session) { result, error in
                    continuation.resume(returning: (result, error))
                }
            }
        }
        func decode(_ result: String?) -> [String: Any]? {
            result.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        }
        guard CraCEFRuntime.hasBrowserDevTools() else {
            fail("The production browser diagnostics target is unavailable")
            return
        }
        let (versionJSON, versionError) = await send("Browser.getVersion")
        let versionFields = decode(versionJSON)
        let (systemJSON, systemError) = await send("SystemInfo.getInfo", params: "")
        let devices = (decode(systemJSON)?["gpu"] as? [String: Any])?["devices"] as? [[String: Any]]
        guard versionError == nil, systemError == nil,
              (versionFields?["product"] as? String)?.hasSuffix("/" + version) == true,
              (versionFields?["protocolVersion"] as? String)?.isEmpty == false,
              let devices, !devices.isEmpty, devices.allSatisfy({ $0["vendorId"] is NSNumber }) else {
            fail("Chromium did not return its pinned browser version and real GPU devices: \(versionError ?? ""), \(systemError ?? "")")
            return
        }
        note("PASS The original browser method received Chromium version and \(devices.count) native GPU device(s)")
        let unsupported = await send("Target.getTargets")
        let invalidSession = await send("Browser.getVersion", session: "fixture")
        let invalidParams = await send("SystemInfo.getInfo", params: #"{"unknown":1}"#)
        guard [unsupported, invalidSession, invalidParams].allSatisfy({ $0.0 == nil && $0.1 != nil }) else {
            fail("Browser diagnostics accepted an unsupported method, session or parameters")
            return
        }
        note("PASS Browser diagnostics rejected target enumeration, a foreign session and extra parameters")
        browserDiagnosticsVerified = true
        completeChecks()
    }

    private func verifyEditing(_ browser: CraBrowser) async {
        func evaluate(_ expression: String) async -> Bool {
            guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
                  let params = String(data: data, encoding: .utf8) else { return false }
            return await withCheckedContinuation { continuation in
                browser.evaluate(inIsolatedWorld: "cra", params: params) { result, error in
                    continuation.resume(returning: error == nil && result?.contains("cra-edit-pass") == true)
                }
            }
        }
        func matches(_ predicate: String) async -> Bool {
            for _ in 0..<20 {
                if await evaluate("(\(predicate)) ? 'cra-edit-pass' : 'cra-edit-wait'") { return true }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return false
        }
        func send(_ name: String, to target: AnyObject? = nil) -> Bool {
            NSApp.sendAction(NSSelectorFromString(name), to: target, from: nil)
        }

        func focusState() -> String {
            let owner = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self)
            let foreground = GetForegroundWindow(), focus = GetFocus()
            let ownerThread = GetWindowThreadProcessId(owner, nil)
            return "UI=\(GetCurrentThreadId()) ownerThread=\(ownerThread) ownerIsForeground=\(owner == foreground) ownerHasFocus=\(owner == focus) childHasFocus=\(IsChild(owner, focus)) keyWindow=\(NSApp.keyWindow === window) pageIsResponder=\(window.firstResponder === browser.containerView)"
        }
        if NSApp.keyWindow !== window { window.makeKeyAndOrderFront(nil) }
        let beforeFocus = focusState()
        browser.setFocused(true)
        let afterFocus = focusState()
        let setup = "const e=document.createElement('textarea');e.id='cra-edit-test';e.value='shared source';document.body.append(e);e.focus();'cra-edit-pass'"
        let editor = "document.getElementById('cra-edit-test')"
        guard await evaluate(setup) else { fail("Could not create the editing test textarea"); return }
        guard window.firstResponder === browser.containerView else {
            fail("Hosted viewport did not own keyboard focus. Before request [\(beforeFocus)], after request [\(afterFocus)], after DOM focus [\(focusState())]"); return
        }
        let actions = [("selectAll:", "\(editor).selectionStart === 0 && \(editor).selectionEnd === 13"),
                       ("delete:", "\(editor).value === ''"), ("undo:", "\(editor).value === 'shared source'"),
                       ("redo:", "\(editor).value === ''")]
        for (name, expected) in actions {
            guard send(name) else { fail("Original responder chain did not dispatch \(name) to the focused page"); return }
            guard await matches(expected) else { fail("Chromium received \(name) but the textarea did not reach its expected state"); return }
        }
        // Do not read or replace the user's clipboard. Observe only the real paste
        // event, cancel its default action before it inserts any data into the DOM.
        let pasteEvent = "document.addEventListener('paste',e=>{e.preventDefault();document.body.dataset.craPasted='seen'},{once:true});'cra-edit-pass'"
        guard await evaluate(pasteEvent), send("pasteAndMatchStyle:", to: window.firstResponder),
              await matches("document.body.dataset.craPasted === 'seen'") else {
            fail("Chromium did not dispatch a user paste from Cra’s Paste and Match Style action")
            return
        }
        let field = NSTextField(frame: NSRect(x: 5, y: 5, width: 200, height: 32))
        field.isEditable = true
        field.stringValue = "native field"
        outer.addSubview(field)
        defer { field.removeFromSuperview() }
        guard window.makeFirstResponder(field), let nativeEditor = field.currentEditor(),
              window.firstResponder === nativeEditor, !send("pasteAndMatchStyle:", to: browser.containerView),
              send("selectAll:"), nativeEditor.selectedRange == NSRange(location: 0, length: 12),
              send("delete:"), field.stringValue.isEmpty, await matches("\(editor).value === ''") else {
            fail("Moving focus to a native field did not isolate its edit commands from the web page")
            return
        }
        editingVerified = true
        note("PASS Original edit actions reached the focused Blink textarea and native field, including plain paste and undo")
        completeChecks()
    }

    private func verifyAppearance(_ browser: CraBrowser) async {
        let key = "browser.theme.color_scheme2"
        let late = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1").path
        func scheme() async -> String? {
            await withCheckedContinuation { continuation in
                browser.evaluate(inIsolatedWorld: "cra",
                                 params: #"{"expression":"matchMedia('(prefers-color-scheme: dark)').matches ? 'cra-dark' : 'cra-light'","returnByValue":true}"#) { result, error in
                    continuation.resume(returning: error == nil ? result : nil)
                }
            }
        }
        func waitForScheme(_ wanted: String) async -> Bool {
            for _ in 0..<12 {
                if await scheme()?.contains(wanted) == true { return true }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            return false
        }
        guard CraCEFRuntime.websiteAppearance() == 1,
              CraCEFRuntime.preference(key, forProfile: late) == "1",
              await waitForScheme("cra-light") else {
            fail("The default renderer or late profile missed the original Light website preference")
            return
        }
        CraCEFRuntime.setWebsiteAppearance(2)
        guard CraCEFRuntime.preference(key, forProfile: late) == "2", await waitForScheme("cra-dark"),
              changedAppearance.isEmpty else {
            fail("Dark website appearance did not update the existing Blink media query and late profile")
            return
        }
        guard CraCEFRuntime.setPreference(key, json: "1", forProfile: late),
              await waitForScheme("cra-light") else {
            fail("The Chromium profile preference did not restore the existing page's Light media query")
            return
        }
        for _ in 0..<12 {
            if changedAppearance == [1] { break }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        guard changedAppearance == [1], CraCEFRuntime.preference(key, forProfile: nil) == "1" else {
            fail("Chromium's native preference did not send a single original settings callback")
            return
        }
        CraCEFRuntime.setWebsiteAppearance(0)
        guard CraCEFRuntime.websiteAppearance() == 0, CraCEFRuntime.preference(key, forProfile: late) == "0" else {
            fail("Automatic website appearance did not restore Chromium's system mode")
            return
        }
        note("PASS Website appearance changed Blink on a live page and synchronized the late profile with original Swift settings")
        appearanceVerified = true
        completeChecks()
    }

    private func verifyFullscreen(_ browser: CraBrowser) {
        guard host.handle != nil else { fail("The fullscreen test lost its owned window"); return }
        if checkNestedWindowFullscreen && windowFrameBeforeFullscreen == nil {
            window.delegate = self
            let view = fullscreenMenu()
            let rootMenu = NSMenu()
            let viewItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
            viewItem.submenu = view
            rootMenu.addItem(viewItem)
            NSApplication.shared.mainMenu = rootMenu
            windowFrameBeforeFullscreen = fullscreenOwnerFrame()
            guard windowFrameBeforeFullscreen != nil, view.performActionForItem(at: 0),
                  window.styleMask.contains(.fullScreen) else {
                fail("The native View command did not fullscreen the browser window first")
                return
            }
        }
        if !fullscreenClickSent {
            fullscreenClickSent = clickFixture(x: 0.85, y: 0.39, right: false)
        } else if !fullscreenExitRequested {
            if browser.currentTitle.hasPrefix("Fullscreen rejected:") {
                fail(browser.currentTitle)
                return
            }
            guard browser.currentTitle == "Cra test document fullscreen", fullscreenEvents == [true],
                  fullscreenNotices.contains(.fullscreen) else { return }
            note("PASS A real Chromium page entered its own fullscreen and the original Swift delegates heard it")
            // The original BrowserManager.show calls this while the old page is
            // still visible. Do the same before any viewport hide can exit it.
            fullscreenExitRequested = true
            if checkNestedWindowFullscreen && windowFullscreenSurvivedPageExit {
                guard pressFullscreenKeyInRenderer() else {
                    fail("The hosted renderer did not own the native focus for F11")
                    return
                }
            } else {
                browser.exitFullscreen()
            }
        } else {
            guard browser.currentTitle == "Cra test document restored", fullscreenEvents == [true, false],
                  fullscreenNotices.last == .some(.none),
                  viewport(requireGeometry: !checkNestedWindowFullscreen || windowFullscreenSurvivedPageExit) != nil else { return }
            if checkNestedWindowFullscreen {
                if !windowFullscreenSurvivedPageExit {
                    guard window.styleMask.contains(.fullScreen),
                          fullscreenOwnerFrame() != windowFrameBeforeFullscreen else {
                        fail("Exiting renderer fullscreen disturbed independent window fullscreen")
                        return
                    }
                    note("PASS Exiting Chromium document fullscreen preserved independent AppKit window fullscreen")
                    windowFullscreenSurvivedPageExit = true
                    fullscreenClickSent = false
                    fullscreenExitRequested = false
                    fullscreenEvents.removeAll()
                    fullscreenNotices.removeAll()
                    return
                }
                guard !window.styleMask.contains(.fullScreen),
                      fullscreenOwnerFrame() == windowFrameBeforeFullscreen else {
                    fail("Exiting nested fullscreen failed to restore the original native window placement")
                    return
                }
                note("PASS View fullscreen exit released Chromium first and restored the original AppKit HWND placement")
            }
            note("PASS Original tab-leave exitFullscreen restored the WebContents DOM and native viewport before hiding it")
            fullscreenVerified = true
            completeChecks()
        }
    }

    private func pressFullscreenKeyInRenderer() -> Bool {
        guard let owner = host.handle?.assumingMemoryBound(to: HWND__.self), let focused = GetFocus(),
              GetForegroundWindow() == owner, focused != owner, IsChild(owner, focused) else { return false }
        var down = INPUT()
        down.type = DWORD(INPUT_KEYBOARD)
        down.ki.wVk = WORD(VK_F11)
        var up = down
        up.ki.dwFlags = DWORD(KEYEVENTF_KEYUP)
        var inputs = [down, up]
        return SendInput(2, &inputs, Int32(MemoryLayout<INPUT>.size)) == 2
    }

    private func fullscreenMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        let item = NSMenuItem(title: "Enter Full Screen", action: Selector("toggleFullScreen:"), keyEquivalent: "\u{f70e}")
        item.keyEquivalentModifierMask = []
        item.target = window
        menu.addItem(item)
        return menu
    }

    private func fullscreenOwnerFrame() -> CGRect? {
        guard let owner = host.handle?.assumingMemoryBound(to: HWND__.self) else { return nil }
        var rect = RECT()
        guard GetWindowRect(owner, &rect) else { return nil }
        return CGRect(x: Int(rect.left), y: Int(rect.top),
                      width: Int(rect.right - rect.left), height: Int(rect.bottom - rect.top))
    }

    func windowExitHostedContentFullscreen(_ sender: NSWindow) -> Bool {
        guard sender === window, checkNestedWindowFullscreen, let browser else { return false }
        browser.exitFullscreen()
        return true
    }

    private func clickFixture(x: Double, y: Double, right: Bool) -> Bool {
        guard let owner = host.handle?.assumingMemoryBound(to: HWND__.self) else { return false }
        if GetForegroundWindow() != owner { window.makeKeyAndOrderFront(nil) }
        guard let viewport = viewport(requireGeometry: false) else { return false }
        let rect = viewport.rect
        let point = POINT(x: rect.left + Int32(Double(rect.right - rect.left) * x),
                          y: rect.top + Int32(Double(rect.bottom - rect.top) * y))
        guard let hit = WindowFromPoint(point), hit != owner,
              GetForegroundWindow() == owner, GetAncestor(hit, UINT(GA_ROOT)) == owner else { return false }
        let desktopWidth = GetSystemMetrics(SM_CXVIRTUALSCREEN)
        let desktopHeight = GetSystemMetrics(SM_CYVIRTUALSCREEN)
        guard desktopWidth > 1, desktopHeight > 1 else { return false }
        var motion = INPUT()
        motion.type = DWORD(INPUT_MOUSE)
        motion.mi.dx = Int32(Int64(point.x - GetSystemMetrics(SM_XVIRTUALSCREEN)) * 65535 / Int64(desktopWidth - 1))
        motion.mi.dy = Int32(Int64(point.y - GetSystemMetrics(SM_YVIRTUALSCREEN)) * 65535 / Int64(desktopHeight - 1))
        motion.mi.dwFlags = DWORD(MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK | MOUSEEVENTF_MOVE)
        var down = INPUT()
        down.type = DWORD(INPUT_MOUSE)
        down.mi.dwFlags = DWORD(right ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_LEFTDOWN)
        var up = down
        up.mi.dwFlags = DWORD(right ? MOUSEEVENTF_RIGHTUP : MOUSEEVENTF_LEFTUP)
        var inputs = [motion, down, up]
        return SendInput(UINT(inputs.count), &inputs, Int32(MemoryLayout<INPUT>.size)) == inputs.count
    }

    private func verifyIncognitoSession(regular: CraBrowser) async {
        func wait(until predicate: () -> Bool) async -> Bool {
            let limit = Date().addingTimeInterval(6)
            while !failed && Date() < limit {
                if predicate() { return true }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        func privatePage() -> CraBrowser {
            let page = CraBrowser(frame: regular.containerView.bounds, url: first.absoluteString,
                                  delegate: self, incognito: true, profilePath: nil)
            regular.containerView.superview?.addSubview(page.containerView)
            return page
        }
        // Each result carries a new title so a previous query cannot satisfy it.
        func cookie(_ page: CraBrowser, write value: String? = nil, expect: String, step: Int) async -> Bool {
            guard await wait(until: { page.hasCommittedLoad && !page.isLoading && page.currentURL == first.absoluteString }) else { return false }
            let assign = value.map { "document.cookie = 'cra_private_check=\($0); path=/';" } ?? ""
            page.executeJavaScript("""
                \(assign)
                document.title = 'Private check \(step) ' +
                    (document.cookie.split('; ').find(v => v.startsWith('cra_private_check=')) || 'absent');
                """)
            return await wait { page.currentTitle == "Private check \(step) \(expect)" }
        }

        let firstPrivate = privatePage()
        let secondPrivate = privatePage()
        defer {
            firstPrivate.containerView.removeFromSuperview()
            secondPrivate.containerView.removeFromSuperview()
        }
        guard await cookie(regular, write: "regular", expect: "cra_private_check=regular", step: 1),
              await cookie(firstPrivate, expect: "absent", step: 2),
              await cookie(firstPrivate, write: "private", expect: "cra_private_check=private", step: 3),
              await cookie(secondPrivate, expect: "cra_private_check=private", step: 4) else {
            fail("Cookie isolation or sharing between active incognito pages failed")
            return
        }
        firstPrivate.close()
        guard await wait(until: { firstPrivate.isClosed }),
              await cookie(secondPrivate, expect: "cra_private_check=private", step: 5) else {
            fail("Closing one private page ended another private page's session")
            return
        }
        CraCEFRuntime.endIncognitoSession()
        guard await wait(until: { secondPrivate.isClosed }) else { fail("Ending incognito left its page alive"); return }
        let nextPrivate = privatePage()
        defer { nextPrivate.close(); nextPrivate.containerView.removeFromSuperview() }
        guard await cookie(nextPrivate, expect: "absent", step: 6),
              await cookie(regular, expect: "cra_private_check=regular", step: 7) else {
            fail("Ending incognito retained private cookies or changed regular cookies")
            return
        }
        incognitoSessionVerified = true
        note("PASS Private pages shared session storage until the last incognito window ended it, and the regular cookie survived")
        completeChecks()
    }

    private nonisolated static func sendZoomKey(owner address: UInt, _ code: Int32, modifiers: [Int32] = []) -> Bool {
        guard let owner = HWND(bitPattern: address), GetForegroundWindow() == owner else { return false }
        var process: DWORD = 0
        guard GetWindowThreadProcessId(owner, &process) != 0, process == GetCurrentProcessId() else { return false }
        let chord = modifiers + [code]
        func input(_ key: Int32, up: Bool) -> INPUT {
            var event = INPUT()
            event.type = DWORD(INPUT_KEYBOARD)
            event.ki.wVk = WORD(key)
            event.ki.dwFlags = up ? DWORD(KEYEVENTF_KEYUP) : 0
            return event
        }
        var events = chord.map { input($0, up: false) } + chord.reversed().map { input($0, up: true) }
        return SendInput(UINT(events.count), &events, Int32(MemoryLayout<INPUT>.size)) == events.count
    }

    private nonisolated static func chooseViewZoomItem(owner address: UInt, thread: DWORD) async -> Bool {
        func inMenu() -> Bool {
            var info = GUITHREADINFO()
            info.cbSize = DWORD(MemoryLayout<GUITHREADINFO>.size)
            return GetGUIThreadInfo(thread, &info) && (info.flags & DWORD(GUI_INMENUMODE)) != 0
        }
        guard sendZoomKey(owner: address, VK_F10) else { return false }
        for _ in 0..<20 where !inMenu() { try? await Task.sleep(for: .milliseconds(50)) }
        guard inMenu(), sendZoomKey(owner: address, VK_DOWN) else { return false }
        try? await Task.sleep(for: .milliseconds(120))
        return sendZoomKey(owner: address, VK_RETURN)
    }

    private func verifyDevTools(_ regular: CraBrowser) async {
        func wait(until predicate: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(10)
            while !failed && Date() < end {
                if predicate() { return true }
                try? await Task.sleep(for: .milliseconds(75))
            }
            return false
        }

        func foregroundInspector(expectedPath: String) -> HWND? {
            guard let window = GetForegroundWindow(), IsWindowVisible(window) else { return nil }
            var process: DWORD = 0
            GetWindowThreadProcessId(window, &process)
            guard process == GetCurrentProcessId() else { return nil }
            var title = [WCHAR](repeating: 0, count: 256)
            guard GetWindowTextW(window, &title, Int32(title.count)) > 0 else { return nil }
            let text = String(decodingCString: title, as: UTF16.self)
            return text.hasPrefix("DevTools") && text.hasSuffix(expectedPath) ? window : nil
        }

        func typeConsoleCommand(_ command: String, into window: HWND) -> Bool {
            guard GetForegroundWindow() == window else { return false }
            func keyboard(_ code: UInt16, flags: DWORD) -> INPUT {
                var event = INPUT()
                event.type = DWORD(INPUT_KEYBOARD)
                event.ki.wScan = code
                event.ki.dwFlags = flags
                return event
            }
            var events = command.utf16.flatMap {
                [keyboard($0, flags: DWORD(KEYEVENTF_UNICODE)),
                 keyboard($0, flags: DWORD(KEYEVENTF_UNICODE | KEYEVENTF_KEYUP))]
            }
            var enter = INPUT()
            enter.type = DWORD(INPUT_KEYBOARD)
            enter.ki.wVk = WORD(VK_RETURN)
            events.append(enter)
            enter.ki.dwFlags = DWORD(KEYEVENTF_KEYUP)
            events.append(enter)
            return SendInput(UINT(events.count), &events, Int32(MemoryLayout<INPUT>.size)) == events.count
        }

        func verify(_ page: CraBrowser, expectedPath: String) async -> Bool {
            let identity = ObjectIdentifier(page)
            guard !page.hasDevTools else { return false }
            let key = String(expectedPath.dropFirst())
            let scriptURL = first.deletingLastPathComponent().appendingPathComponent("devtools-target-\(key).js")
            page.executeJavaScript("""
                const script = document.createElement('script');
                script.src = '\(scriptURL.absoluteString)';
                document.head.appendChild(script);
                """)
            guard await wait(until: { page.currentTitle == "Cra mapped script ready" }) else {
                note("DevTools fixture script failed to load for \(expectedPath): \(page.currentTitle)")
                return false
            }
            page.devToolsAction = "console"
            page.showDevTools()
            let mapReceipt = root.appendingPathComponent("devtools-map-\(key).requested").path
            guard await wait(until: {
                page.hasDevTools && devToolsOpened.contains(identity) &&
                    foregroundInspector(expectedPath: expectedPath) != nil &&
                    FileManager.default.fileExists(atPath: mapReceipt)
            }), let inspector = foregroundInspector(expectedPath: expectedPath) else {
                note("DevTools open state for \(expectedPath): native=\(page.hasDevTools), opened=\(devToolsOpened.contains(identity)), mapped=\(FileManager.default.fileExists(atPath: mapReceipt))")
                return false
            }
            let expression = "if (location.pathname === '\(expectedPath)') document.title = 'Cra inspected \(expectedPath)'"
            guard typeConsoleCommand(expression, into: inspector),
                  await wait(until: { page.currentTitle == "Cra inspected \(expectedPath)" }) else {
                note("DevTools Console did not reach its selected page \(expectedPath): \(page.currentTitle)")
                return false
            }
            note("PASS DevTools’ foreground Console inspected \(expectedPath) and fetched its source map")
            page.closeDevTools()
            guard await wait(until: {
                !page.hasDevTools && devToolsClosed.contains(identity) && !IsWindow(inspector)
            }) else {
                note("DevTools close state for \(expectedPath): native=\(page.hasDevTools), closed=\(devToolsClosed.contains(identity)), window=\(IsWindow(inspector))")
                return false
            }
            return true
        }

        guard await verify(regular, expectedPath: "/first") else {
            fail("The regular window did not open, target, and close its bundled DevTools frontend")
            return
        }
        let little = NSWindow(contentRect: CGRect(x: 130, y: 130, width: 540, height: 420),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let littleHost = PlatformWindow(window: little)
        let holder = NSView(frame: CGRect(x: 0, y: 0, width: 540, height: 420))
        little.contentView = holder
        let privatePage = CraBrowser(frame: holder.bounds, url: second.absoluteString, delegate: self,
                                     incognito: true, profilePath: nil)
        holder.addSubview(privatePage.containerView)
        privatePage.containerView.autoresizingMask = [.width, .height]
        defer {
            privatePage.close()
            littleHost.close()
        }
        guard littleHost.open(title: "Cra hosted DevTools little window"),
              await wait(until: { privatePage.currentTitle == "Cra DOM second" }),
              await verify(privatePage, expectedPath: "/second"),
              regular.currentTitle == "Cra inspected /first" else {
            fail("The private little window did not use its own page's bundled DevTools frontend and source map")
            return
        }
        note("PASS Native bundled DevTools opened, inspected the selected regular and private pages, loaded their source maps, and closed")
        devToolsVerified = true
        completeChecks()
    }

    private func verifyPrinting(_ regular: CraBrowser) async {
        func wait(until predicate: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(10)
            while !failed && Date() < end {
                if predicate() { return true }
                try? await Task.sleep(for: .milliseconds(80))
            }
            return false
        }
        func verifiedDialog(for page: CraBrowser, key: String) async -> Bool {
            page.executeJavaScript("""
                addEventListener('beforeprint', () => { document.title = 'Cra print document \(key)' }, { once: true });
                document.title = 'Cra print document ready \(key)';
                """)
            guard await wait(until: { page.currentTitle == "Cra print document ready \(key)" }) else { return false }
            page.setFocused(true)
            write("open and cancel", to: "print-\(key).request")
            page.print()
            return await wait {
                page.currentTitle == "Cra print document \(key)" &&
                    FileManager.default.fileExists(atPath: root.appendingPathComponent("print-\(key).pass").path)
            }
        }

        guard await verifiedDialog(for: regular, key: "regular") else {
            fail("The regular page did not open and cancel its owned system print dialog")
            return
        }
        let little = NSWindow(contentRect: CGRect(x: 130, y: 130, width: 540, height: 420),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let littleHost = PlatformWindow(window: little)
        let holder = NSView(frame: CGRect(x: 0, y: 0, width: 540, height: 420))
        little.contentView = holder
        let selected = CraBrowser(frame: holder.bounds, url: second.absoluteString, delegate: self,
                                  incognito: true, profilePath: nil)
        holder.addSubview(selected.containerView)
        selected.containerView.autoresizingMask = [.width, .height]
        defer {
            selected.close()
            littleHost.close()
        }
        guard littleHost.open(title: "Cra hosted print little window"),
              await wait(until: { selected.currentTitle == "Cra DOM second" }),
              await verifiedDialog(for: selected, key: "little"),
              regular.currentTitle == "Cra print document regular" else {
            fail("The separate little-window page did not open and cancel its owned system print dialog")
            return
        }
        note("PASS Original Print opened cancelable Windows system dialogs for both selected documents and their actual owners")
        printingVerified = true
        completeChecks()
    }

    private func verifyZoom(_ browser: CraBrowser) async {
        func evaluateNumber(_ expression: String) async -> Double? {
            let params = #"{"expression":"\#(expression)","returnByValue":true}"#
            return await withCheckedContinuation { continuation in
                browser.evaluate(inIsolatedWorld: "cra", params: params) { result, _ in
                    let response = result.flatMap {
                        (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
                    }
                    let number = (response?["result"] as? [String: Any])?["value"] as? NSNumber
                    continuation.resume(returning: number?.doubleValue)
                }
            }
        }
        func waitFor(_ expression: String, value: Double) async -> Bool {
            for _ in 0..<24 {
                if let result = await evaluateNumber(expression), abs(result - value) < 0.015 { return true }
                if failed { break }
                try? await Task.sleep(for: .milliseconds(75))
            }
            return false
        }

        guard let hostHandle = host.handle, let initialDPR = await evaluateNumber("devicePixelRatio"), initialDPR > 0,
              browser.zoomLevel() == 0, !browser.chromeZoomBubbleShowing() else {
            fail("Chromium has no baseline page zoom state")
            return
        }
        let originalMenu = NSApplication.shared.mainMenu
        defer { NSApplication.shared.mainMenu = originalMenu }
        let menu = NSMenu()
        let viewItem = menu.addItem(withTitle: "View", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu
        let zoomIn = Selector(HostedChromiumTest.self, sender: NSMenuItem.self) { target, _ in
            guard let browser = target.browser else { return }
            let level = PageZoomSteps.next(from: browser.zoomLevel(), zoomIn: true) ?? browser.zoomLevel()
            browser.setZoomLevel(level)
            target.zoomLabels.append(PageZoomSteps.label(level: level))
        }
        let zoomItem = viewMenu.addItem(withTitle: "Zoom In", action: zoomIn, keyEquivalent: "=")
        zoomItem.keyEquivalentModifierMask = [.command, .shift]
        zoomItem.target = self
        let reset = Selector(HostedChromiumTest.self, sender: NSMenuItem.self) { target, _ in
            guard let browser = target.browser else { return }
            browser.setZoomLevel(0)
            browser.sendDevToolsMethod("Emulation.setPageScaleFactor", params: #"{"pageScaleFactor":1}"#) { _, _ in }
            target.zoomLabels.append(PageZoomSteps.label(level: 0))
        }
        let resetItem = viewMenu.addItem(withTitle: "Zoom to Actual Size", action: reset, keyEquivalent: "0")
        resetItem.target = self
        NSApplication.shared.mainMenu = menu

        let ownerAddress = UInt(bitPattern: hostHandle)
        let owner = hostHandle.assumingMemoryBound(to: HWND__.self)
        browser.setFocused(true)
        browser.executeJavaScript("""
            addEventListener('keydown', event => {
                if (event.ctrlKey && (event.code === 'Equal' || event.key === '+')) {
                    document.title = 'Cra renderer received declined zoom key';
                    event.preventDefault();
                }
            });
            document.title = 'Cra renderer zoom listener ready';
            """)
        for _ in 0..<24 where browser.currentTitle != "Cra renderer zoom listener ready" {
            try? await Task.sleep(for: .milliseconds(75))
        }
        guard browser.currentTitle == "Cra renderer zoom listener ready" else {
            fail("The hosted page could not install its zoom key listener")
            return
        }
        zoomItem.isEnabled = false
        guard Self.sendZoomKey(owner: ownerAddress, VK_OEM_PLUS, modifiers: [VK_CONTROL, VK_SHIFT]) else {
            fail("Could not send the disabled zoom shortcut to the hosted page")
            return
        }
        for _ in 0..<24 where browser.currentTitle != "Cra renderer received declined zoom key" {
            try? await Task.sleep(for: .milliseconds(75))
        }
        guard browser.currentTitle == "Cra renderer received declined zoom key", browser.zoomLevel() == 0 else {
            fail("Declining a zoom shortcut intercepted the webpage's key event")
            return
        }
        zoomItem.isEnabled = true
        guard Self.sendZoomKey(owner: ownerAddress, VK_OEM_PLUS, modifiers: [VK_CONTROL, VK_SHIFT]),
              await waitFor("devicePixelRatio", value: initialDPR * 1.1),
              zoomLabels == ["110%"], !browser.chromeZoomBubbleShowing() else {
            fail("Ctrl+Plus did not apply the first Chromium preset without a duplicate bubble")
            return
        }
        _ = SetFocus(owner)
        let menuThread = GetWindowThreadProcessId(owner, nil)
        // Native menu tracking may run a nested loop on the window thread.
        let selected = await Task.detached {
            await Self.chooseViewZoomItem(owner: ownerAddress, thread: menuThread)
        }.value
        guard selected, await waitFor("devicePixelRatio", value: initialDPR * 1.25),
              zoomLabels == ["110%", "125%"], !browser.chromeZoomBubbleShowing() else {
            fail("Choosing Zoom In in the View menu did not apply Chromium’s second preset")
            return
        }
        let scaled: Bool = await withCheckedContinuation { continuation in
            browser.sendDevToolsMethod("Emulation.setPageScaleFactor", params: #"{"pageScaleFactor":1.5}"#) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
        guard scaled, await waitFor("visualViewport.scale", value: 1.5) else {
            fail("Chromium’s real visual viewport did not apply page scale")
            return
        }
        browser.setFocused(true)
        guard Self.sendZoomKey(owner: ownerAddress, 0x30, modifiers: [VK_CONTROL]),
              await waitFor("visualViewport.scale", value: 1), await waitFor("devicePixelRatio", value: initialDPR),
              zoomLabels == ["110%", "125%", "100%"], browser.zoomLevel() == 0, !browser.chromeZoomBubbleShowing() else {
            fail("Ctrl+0 did not reset both Chromium zoom and visual viewport scale")
            return
        }
        note("PASS The webpage received Ctrl+Plus when Cra's menu declined it")
        note("PASS Ctrl+Plus, native View Zoom In, and Ctrl+0 changed real Chromium zoom and reset pinch scale without a duplicate bubble")
        zoomVerified = true
        completeChecks()
    }

    private func verifyPageScript(_ browser: CraBrowser) async {
        func waitForTitle(_ title: String) async -> Bool {
            let expires = Date().addingTimeInterval(6)
            while !failed && Date() < expires {
                if browser.currentTitle == title { return true }
                try? await Task.sleep(for: .milliseconds(70))
            }
            return false
        }

        guard !browser.isCapturingMedia else { fail("Unexpected camera or microphone capture in the fixture"); return }
        browser.executeJavaScript("document.title = 'Cra command reached the wrong document'", inDevTools: true)
        browser.executeJavaScript("window.craMainWorldMarker = 'app-✓'; document.dispatchEvent(new Event('cra-main-world'))")
        guard await waitForTitle("Cra main-world script ran"), !scriptChangedWrongDocument else {
            fail("The original page script missed the main world or a missing DevTools frontend targeted the page")
            return
        }
        let response: String? = await withCheckedContinuation { continuation in
            browser.evaluate(inIsolatedWorld: "cra",
                             params: #"{"expression":"typeof window.craMainWorldMarker","returnByValue":true}"#) { result, _ in
                continuation.resume(returning: result)
            }
        }
        guard let data = response?.data(using: .utf8),
              let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = reply["result"] as? [String: Any], result["value"] as? String == "undefined" else {
            fail("Isolated evaluation saw a global set by the app's main-world script")
            return
        }
        browser.executeJavaScript("document.dispatchEvent(new Event('cra-synthetic-capture'))", inDevTools: false)
        guard await waitForTitle("Cra synthetic canvas track live"),
              !browser.isCapturingMedia, !reportedUserMedia else {
            fail("The Chrome camera and microphone indicator misclassified synthetic canvas capture")
            return
        }
        browser.executeJavaScript("window.craFixtureTrack?.stop()")
        let destination = first.deletingLastPathComponent().appendingPathComponent("script-landing")
        browser.loadURL(destination.absoluteString)
        browser.executeJavaScript("document.title = 'Cra command reached the wrong document'")
        guard await waitForTitle("Cra DOM script-landing"), browser.currentURL == destination.absoluteString,
              !scriptChangedWrongDocument, !browser.isCapturingMedia else {
            fail("A page script crossed a provisional navigation")
            return
        }
        note("PASS Original page JavaScript ran in the main world, stayed separate from isolated evaluation, and respected navigation and missing DevTools")
        note("PASS Chromium's camera and microphone indicator excluded a real synthetic canvas stream")
        pageScriptVerified = true
        completeChecks()
    }

    private func verifyChromeCommands(_ browser: CraBrowser) async {
        guard !browser.runChromeCommand("IDC_NEW_WINDOW"),
              !browser.runChromeCommand("IDC_ROUTE_MEDIA\0") else {
            fail("A Chrome command outside the exact allowlist was accepted")
            return
        }
        note("PASS The original browser command API rejected unlisted and embedded-NUL names")
        for (key, command) in [("task-manager", "IDC_TASK_MANAGER"), ("cast", "IDC_ROUTE_MEDIA")] {
            guard browser.runChromeCommand(command) else {
                fail("Chromium rejected \(command)")
                return
            }
            write("accepted", to: "\(key).request")
            let expires = Date().addingTimeInterval(9)
            while !FileManager.default.fileExists(atPath: root.appendingPathComponent("\(key).pass").path) {
                guard Date() < expires, !failed else {
                    fail("No visible Chromium window confirmed \(command)")
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        note("PASS The original browser command API opened native Chromium Task Manager and Cast windows")
        commandsVerified = true
        completeChecks()
    }

    private func showLinkMenu(_ browser: CraBrowser) {
        guard !linkMenuStarted, clickFixture(x: 0.85, y: 0.225, right: true) else { return }
        linkMenuStarted = true
        write("ready", to: "link-menu.request")
    }

    #if !CRA_INSTALLED_UPGRADE
    private func verifyWebsiteRules(_ browser: CraBrowser) async {
        let named = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1").path
        let missing = DataFolderPath.craChromiumDirectory.appendingPathComponent("Missing").path
        let approved = "https://allowed.example.invalid/handle?url=%s"
        let ignored = "https://ignored.example.invalid/handle?url=%s"
        let rows = CraCEFRuntime.linkHandlers(forProfile: named)
        guard CraCEFRuntime.supportsLinkHandlers, rows.contains(where: {
            ($0["url"] as? String) == approved && ($0["isDefault"] as? Bool) == false && ($0["blocked"] as? Bool) == false
        }), rows.contains(where: {
            ($0["url"] as? String) == ignored && ($0["blocked"] as? Bool) == true
        }), !CraCEFRuntime.linkHandlers(forProfile: nil).contains(where: { ($0["url"] as? String) == approved }),
              !CraCEFRuntime.removeLinkHandler("web+cra", url: approved, blocked: true, profilePath: named),
              !CraCEFRuntime.removeLinkHandler("web+cra", url: approved, blocked: false, profilePath: missing),
              CraCEFRuntime.removeLinkHandler("web+cra", url: approved, blocked: false, profilePath: named),
              CraCEFRuntime.removeLinkHandler("web+cra", url: ignored, blocked: true, profilePath: named),
              !CraCEFRuntime.linkHandlers(forProfile: named).contains(where: { ($0["scheme"] as? String) == "web+cra" }),
              CraCEFRuntime.loadState(ofProfile: missing) == 0 else {
            fail("Registered and ignored websites did not round-trip in the correct profile: \(rows)")
            return
        }
        note("PASS Original Websites settings listed and removed real registered and ignored Chromium protocol handlers")
        CraCEFRuntime.setBlockedDomains(["tracker.localhost"])
        defer {
            CraCEFRuntime.setContentBlockingEnabled(false)
            CraCEFRuntime.setContentBlockingPausedHosts([])
            CraCEFRuntime.setBlockedDomains([])
        }
        let trials = [(false, false, true), (true, false, false), (true, true, true),
                      (true, false, false), (false, false, true)]
        for (step, trial) in trials.enumerated() {
            let (enabled, paused, allowed) = trial
            CraCEFRuntime.setContentBlockingEnabled(enabled)
            CraCEFRuntime.setContentBlockingPausedHosts(paused ? ["127.0.0.1"] : [])
            let page = first.deletingLastPathComponent().appendingPathComponent("filter-page-\(step)")
            browser.loadURL(page.absoluteString)
            let expected = "Cra resource \(allowed ? "loaded" : "blocked") \(step)"
            for _ in 0..<60 {
                if browser.currentTitle == expected { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard browser.currentTitle == expected else {
                fail("Original request blocker expected \(expected), saw \(browser.currentTitle)")
                return
            }
        }
        websiteRulesVerified = true
        note("PASS Original domain blocker toggled live third-party requests and honored the paused top-level site")
        completeChecks()
    }

    private func verifyInstalledWebApps() async {
        func matchingApps(_ profile: String?, id: String) -> [[String: Any]] {
            CraCEFRuntime.installedApps(forProfile: profile).filter { ($0["id"] as? String) == id }
        }
        func remove(_ id: String, profile: String?) async -> Bool {
            await withCheckedContinuation { completion in
                CraCEFRuntime.uninstallApp(id, profilePath: profile) { completion.resume(returning: $0) }
            }
        }
        func appWindows() -> Set<HWND> {
            var windows = Set<HWND>()
            var candidate = GetTopWindow(nil)
            while let hwnd = candidate {
                var process: DWORD = 0
                GetWindowThreadProcessId(hwnd, &process)
                var windowClass = [WCHAR](repeating: 0, count: 80)
                if process == GetCurrentProcessId(), IsWindowVisible(hwnd),
                   GetClassNameW(hwnd, &windowClass, Int32(windowClass.count)) > 0,
                   String(decodingCString: windowClass, as: UTF16.self) == "Chrome_WidgetWin_1" {
                    windows.insert(hwnd)
                }
                candidate = GetWindow(hwnd, UINT(GW_HWNDNEXT))
            }
            return windows
        }

        let profile = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1").path
        let start = URL(string: "/pwa/start", relativeTo: first)!.absoluteURL
        let scope = URL(string: "/pwa/", relativeTo: first)!.absoluteURL
        let page = CraBrowser(frame: frame.bounds, url: start.absoluteString, delegate: nil,
                              incognito: false, profilePath: profile)
        let originalView = browser?.containerView
        originalView?.isHidden = true
        frame.addSubview(page.containerView)
        page.containerView.autoresizingMask = [.width, .height]
        defer {
            page.containerView.removeFromSuperview()
            page.close()
            originalView?.isHidden = false
        }
        for _ in 0..<60 {
            if page.hasCommittedLoad, page.currentTitle == "Cra Loopback PWA" { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard page.hasCommittedLoad, page.currentTitle == "Cra Loopback PWA" else {
            fail("The loopback PWA did not load in the named test profile")
            return
        }

        let preview: [String: Any]? = await withCheckedContinuation { ready in
            page.prepareAppInstall { ready.resume(returning: $0) }
        }
        guard preview?["name"] as? String == "Cra Loopback PWA",
              preview?["startURL"] as? String == start.absoluteString,
              preview?["scope"] as? String == scope.absoluteString,
              preview?["hasManifest"] as? Bool == true,
              ((preview?["icon"] as? Data)?.count ?? 0) > 0 else {
            page.finishAppInstall(named: nil) { _ in }
            fail("Chromium did not read the original loopback manifest, scope and PNG")
            return
        }

        let name = "Cra Loopback PWA " + Foundation.UUID().uuidString
        let installed: String? = await withCheckedContinuation { done in
            page.finishAppInstall(named: name) { done.resume(returning: $0) }
        }
        guard let id = installed else {
            fail("The genuine Chromium PWA install did not complete")
            return
        }

        let rows = matchingApps(profile, id: id)
        let correct = rows.count == 1 && rows[0]["name"] as? String == name
            && rows[0]["startURL"] as? String == start.absoluteString
            && rows[0]["scope"] as? String == scope.absoluteString
            && matchingApps(nil, id: id).isEmpty
        let visibleBefore = appWindows()
        let wrongProfileLaunch = CraCEFRuntime.launchApp(id, profilePath: nil)
        let wrongProfileRemoval = await remove(id, profile: nil)
        let launch = CraCEFRuntime.launchApp(id, profilePath: profile)
        var openedWindows = Set<HWND>()
        if launch {
            for _ in 0..<50 {
                openedWindows = appWindows().subtracting(visibleBefore)
                if !openedWindows.isEmpty { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }

        let removed = await remove(id, profile: profile)
        var appClosed = false
        for _ in 0..<30 {
            if appWindows().isDisjoint(with: openedWindows) { appClosed = true; break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let leftNamed = matchingApps(profile, id: id)
        let leftDefault = matchingApps(nil, id: id)
        guard correct, !wrongProfileLaunch, !wrongProfileRemoval, launch, !openedWindows.isEmpty,
              removed, appClosed, leftNamed.isEmpty, leftDefault.isEmpty else {
            fail("Installed app check failed: registry=\(correct), wrong profile=\(wrongProfileLaunch)/\(wrongProfileRemoval), launched=\(launch)/\(!openedWindows.isEmpty), removed=\(removed), closed=\(appClosed)")
            return
        }
        installedWebAppsVerified = true
        note("PASS Installed web app profile isolation, original manifest, visible launch and native removal")
        completeChecks()
    }

    private func verifyHistory() async {
        func search(_ path: String?, limit: Int = 20) async -> [[String: Any]] {
            await withCheckedContinuation { continuation in
                CraCEFRuntime.searchHistory("127", profilePath: path, maxCount: limit) { rows in
                    continuation.resume(returning: rows)
                }
            }
        }
        func urls(_ rows: [[String: Any]]) -> Set<String> {
            Set(rows.compactMap { $0["url"] as? String })
        }
        var rows: [[String: Any]] = []
        for _ in 0..<30 {
            rows = await search(nil)
            if urls(rows).isSuperset(of: [first.absoluteString, second.absoluteString]) { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let named = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1").path
        let missing = DataFolderPath.craChromiumDirectory.appendingPathComponent("Missing").path
        guard urls(rows).isSuperset(of: [first.absoluteString, second.absoluteString]),
              rows.allSatisfy({ ($0["lastVisit"] as? Double ?? 0) > 0 && ($0["visitCount"] as? Int ?? 0) > 0 &&
                                $0["typedCount"] is Int && $0["title"] is String }),
              await search(nil, limit: 1).count == 1, await search(named).isEmpty,
              !CraCEFRuntime.deleteHistoryURL(second.absoluteString, profilePath: missing),
              !CraCEFRuntime.deleteHistoryURL("not a URL", profilePath: nil),
              CraCEFRuntime.loadState(ofProfile: missing) == 0 else {
            fail("Profile history search lost rows, fields, limit or profile isolation: \(urls(rows))")
            return
        }
        guard CraCEFRuntime.deleteHistoryURL(second.absoluteString, profilePath: nil) else {
            fail("Chromium refused deletion from the active profile")
            return
        }
        let remaining = urls(await search(nil))
        guard remaining.contains(first.absoluteString), !remaining.contains(second.absoluteString) else {
            fail("Deletion failed to remove only the selected history row")
            return
        }
        historyVerified = true
        note("PASS Shared command bar history query found both visits, honored profile and limit, and deleted just the selected URL")
        completeChecks()
    }

    private func showTabMenu() {
        guard !tabMenuShowing else { return }
        guard let newTab = CraCEFRuntime.chromiumString(.openLinkInNewTab),
              let lens = CraCEFRuntime.chromiumString(.searchLensForImage),
              let web = CraCEFRuntime.chromiumString(.searchWebForImage),
              let image = PageMenuLabels.imageSearch(lensLabel: lens.replacingOccurrences(of: "$1", with: "Google"),
                                                     lensTemplate: lens, webTemplate: web),
              PageMenuLabels.withoutMnemonics(image) == "Search Google for Image" else {
            fail("Original image menu model could not read Chromium's installed English strings")
            return
        }
        let item = LinkMenu.item(switchesToTab: tabMenuCount == 1, newTabTitle: newTab)
        CraCEFRuntime.setLinkMenuTitle(item.title, opensInBackground: item.opensInBackground)
        guard clickFixture(x: 0.85, y: 0.225, right: true) else { return }
        tabMenuShowing = true
        write(PageMenuLabels.withoutMnemonics(item.title), to: "tab-menu-\(tabMenuCount).request")
    }

    private func translationCommand(_ browser: CraBrowser, _ method: String,
                                    parameters: String = "{}") -> PageTranslation? {
        var result: PageTranslation?
        browser.sendDevToolsMethod(method, params: parameters) { value, error in
            if let error { self.fail("Native \(method) failed: \(error)") }
            result = value.flatMap(PageTranslation.init(json:))
        }
        return result
    }

    private func verifyTranslation(_ browser: CraBrowser) {
        let address = translationURL.absoluteString
        guard !translationMenuStarted, successfulURLs.contains(address), browser.currentURL == address,
              viewport() != nil else { return }
        if translationStateVerified {
            guard clickFixture(x: 0.20, y: 0.25, right: true) else { return }
            translationMenuStarted = true
            write("ready", to: "translation-menu.request")
            return
        }
        guard let state = translationCommand(browser, "Cra.getTranslateState") else {
            if !failed { fail("Chromium returned no translation state") }
            return
        }
        // Language detection and the translate offer arrive after navigation.
        guard sawFrenchTranslationState, state.source == "fr", state.offersTranslation else { return }
        guard state.url == address, state.target == "en", state.languages.contains("en"), state.languages.contains("fr"),
              !state.neverSite, !state.translated, !state.pending else {
            fail("Unexpected native translation state for the French fixture"); return
        }
        guard translationCommand(browser, "Cra.neverTranslateSite")?.neverSite == true,
              translationCommand(browser, "Cra.getTranslateState")?.neverSite == true,
              translationCommand(browser, "Cra.neverTranslateSite", parameters: #"{"never":false}"#)?.neverSite == false,
              let reverted = translationCommand(browser, "Cra.revertTranslation"),
              reverted.url == address, !reverted.pending, !reverted.translated else {
            fail("Native translation did not set and clear the site preference or handle revert"); return
        }
        browser.sendDevToolsMethod("Cra.getTranslateState", params: "[]") { value, error in
            guard value == nil, error?.contains("-32602") == true else {
                self.fail("Native translation did not reject non-object parameters"); return
            }
        }
        guard !failed else { return }
        note("PASS Native Chromium reported French translation state and target languages, round-tripped the site preference, handled baseline revert and rejected invalid parameters")
        translationStateVerified = true
    }

    func browser(_ browser: CraBrowser, didChangeTranslateState json: String) {
        guard phase == .translation, browser === self.browser,
              let state = PageTranslation(json: json), state.url == translationURL.absoluteString else { return }
        if state.source == "fr", state.offersTranslation { sawFrenchTranslationState = true }
    }

    func browserRequestsPageTranslation(_ browser: CraBrowser) {
        guard phase == .translation, translationMenuStarted, browser === self.browser,
              browser.currentURL == translationURL.absoluteString else { return }
        note("PASS Native Chromium Translate context command reached Cra's page delegate")
        note("SKIP External translation service and translated DOM were not exercised")
        translationVerified = true
        completeChecks()
    }
    #endif

    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        guard phase == .tabMenu, browser === self.browser, tabMenuShowing else { return }
        guard url == second.absoluteString, background == (tabMenuCount == 0) else {
            fail("Native tab command returned incorrect URL or foreground setting")
            return
        }
        tabMenuShowing = false
        tabMenuCount += 1
        if tabMenuCount == 2 {
            note("PASS Original LinkMenu received foreground and background actions from the localized Chromium menu")
            completeChecks()
        }
    }

    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow) {
        guard phase == .linkMenu, browser === self.browser else { return }
        guard url == second.absoluteString, kind == .little else {
            fail("The real menu returned unexpected link window \(kind) for \(url)")
            return
        }
        note("PASS Native Chromium Little Window context action reached the original Swift delegate")
        linkMenuVerified = true
        completeChecks()
    }

    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {
        if phase == .fullscreen, browser === self.browser {
            fullscreenEvents.append(fullscreen)
            if !fullscreen && checkNestedWindowFullscreen { window.hostedContentFullscreenDidEnd() }
        }
    }

    func browser(_ browser: CraBrowser, exclusiveAccessNotice notice: CraExclusiveAccessNotice, force: Bool) {
        if phase == .fullscreen, browser === self.browser { fullscreenNotices.append(notice) }
    }

    private func verifyPluginFetches(tls: String) async {
        struct Reply {
            let status: Int
            let url: String
            let mime: String
            let body: String
        }
        let base = first.deletingLastPathComponent()
        let cache = DataFolderPath.craChromiumDirectory
        let headers = ["X-Cra-Fixture": "original"]
        func request(_ url: URL, headers: [String: String]? = nil, profile: String? = nil) async -> Reply {
            await withCheckedContinuation { continuation in
                CraCEFRuntime.fetchPluginURL(url.absoluteString, headers: headers, profilePath: profile) { status, url, mime, body in
                    continuation.resume(returning: Reply(status: status, url: url, mime: mime, body: body))
                }
            }
        }
        guard let untrusted = URL(string: tls), untrusted.scheme == "https", untrusted.host == "127.0.0.1" else {
            fail("Expected an untrusted loopback TLS fixture")
            return
        }

        let protected = base.appendingPathComponent("plugin-authenticated")
        let selected = await request(protected, headers: headers, profile: cache.appendingPathComponent("Default").path)
        let legacyDefault = await request(protected, headers: headers, profile: "")
        let other = await request(protected, headers: headers, profile: cache.appendingPathComponent("Profile 1").path)
        guard selected.status == 200, selected.mime == "text/plain", selected.body == "profile cookie confirmed",
              legacyDefault.status == 200, other.status == 401, other.body == "sign in required" else {
            fail("Plugin fetch did not use the selected profile cookies or preserve HTTP errors (default \(selected.status), named \(other.status))")
            return
        }
        let missing = await request(protected, headers: headers, profile: cache.appendingPathComponent("Missing profile").path)
        let injected = await request(protected, headers: ["Cookie": "cra_plugin_fixture=selected"])
        guard missing.status == 0, injected.status == 0 else {
            fail("Plugin fetch accepted a missing profile or caller-supplied cookies")
            return
        }
        note("PASS Chromium plugin fetch used cookies from the exact selected profile without accepting injected credentials")

        let redirected = await request(base.appendingPathComponent("plugin-redirect"))
        let oversized = await request(base.appendingPathComponent("plugin-large"))
        let badTLS = await request(untrusted.appendingPathComponent("plugin-authenticated"), headers: headers)
        guard redirected.status == 302, redirected.url == base.appendingPathComponent("plugin-must-not-visit").absoluteString,
              redirected.body.isEmpty, oversized.status == 0, oversized.body.isEmpty, badTLS.status == 0 else {
            fail("Plugin redirect, response limit or TLS rejection failed (redirect \(redirected.status), size \(oversized.status), TLS \(badTLS.status))")
            return
        }
        note("PASS Plugin redirects were returned without following, oversized bodies failed, and untrusted TLS was rejected")

        #if !CRA_INSTALLED_UPGRADE
        func preview(_ path: String, headers: [String: String]? = nil, profile: String? = nil) async -> Reply {
            await withCheckedContinuation { continuation in
                CraCEFRuntime.fetchURL(base.appendingPathComponent(path).absoluteString, headers: headers, profilePath: profile) {
                    status, url, mime, body in
                    continuation.resume(returning: Reply(status: status, url: url, mime: mime, body: body))
                }
            }
        }
        let defaultProfile = cache.appendingPathComponent("Default").path
        let namedProfile = cache.appendingPathComponent("Profile 1").path
        let feed = await preview("preview-redirect", profile: defaultProfile)
        let namedFeed = await preview("preview-redirect", profile: namedProfile)
        let parsed = GmailPreview.parse(feed.body)
        // Chromium may sniff the MIME type. The original favorite uses status and parsed body.
        guard feed.status == 200,
              feed.url == base.appendingPathComponent("preview-feed").absoluteString, parsed?.unread == 1,
              parsed?.mails.first?.subject == "Fixture & mail", parsed?.mails.first?.from == "Cra fixture",
              namedFeed.status == 401, GmailPreview.parse(namedFeed.body) == nil else {
            fail("Favorite Preview failed after redirect (status \(feed.status), named \(namedFeed.status), " +
                 "url \(feed.url), mime \(feed.mime), bytes \(feed.body.utf8.count), unread \(parsed?.unread ?? -1))")
            return
        }
        let cross = await preview("preview-cross-origin", headers: headers, profile: defaultProfile)
        let invalid = await preview("preview-feed", headers: ["Authorization": "synthetic-test-value"])
        let large = await preview("preview-large")
        let tooLarge = await preview("preview-too-large")
        guard cross.status == 200, URL(string: cross.url)?.host == "localhost", cross.body == "clean redirect",
              invalid.status == 0, large.status == 200, large.body.utf8.count == 6 * 1024 * 1024 + 1,
              tooLarge.status == 0, tooLarge.body.isEmpty else {
            fail("Favorite Preview redirect isolation or body bounds failed (cross \(cross.status), large \(large.status), oversized \(tooLarge.status))")
            return
        }
        note("PASS Original Favorite Preview API and Gmail parser exercised profile isolation, safe redirects and response bounds")
        #endif

        var delivered = false
        let cancel = CraCEFRuntime.startPluginURLFetch(base.appendingPathComponent("plugin-cancel").absoluteString,
                                                      headers: nil, profilePath: nil) { _, _, _, _ in
            delivered = true
        }
        let started = root.appendingPathComponent("plugin.cancel-started")
        for _ in 0..<50 {
            if FileManager.default.fileExists(atPath: started.path) { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        cancel()
        guard FileManager.default.fileExists(atPath: started.path), !delivered else {
            fail("The cancellable request did not reach the fixture before cancellation")
            return
        }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        guard !delivered else { fail("A cancelled plugin fetch delivered a late response"); return }
        note("PASS Live profile plugin fetch check completed")
        completeChecks()
    }

    private var privacyURL: URL {
        first.deletingLastPathComponent().appendingPathComponent("privacy").appendingPathComponent(privacyStep)
    }

    private func navigatePrivacy(_ browser: CraBrowser) { browser.loadURL(privacyURL.absoluteString) }

    private func setPrivacy(_ enabled: Bool) {
        CraCEFRuntime.setHttpsOnlyModeEnabled(enabled)
        CraCEFRuntime.setFingerprintingProtectionEnabled(enabled)
    }

    private func verifyPrivacy(enabled: Bool) -> Bool {
        let named = DataFolderPath.craChromiumDirectory.appendingPathComponent("Profile 1").path
        for path: String? in [nil, named] {
            let value = enabled ? "true" : "false"
            guard CraCEFRuntime.preference("https_only_mode_enabled", forProfile: path) == "false",
                  CraCEFRuntime.preference("https_first_balanced_mode_enabled", forProfile: path) == value,
                  CraCEFRuntime.preference("cra.fingerprinting_protection", forProfile: path) == value else {
                fail("Registered privacy preferences did not match in " + (path ?? "Default"))
                return false
            }
        }
        return true
    }

    private func capture(_ browser: CraBrowser) {
        phase = .screenshot
        browser.sendDevToolsMethod("Page.captureScreenshot", params: #"{"format":"png","fromSurface":true,"captureBeyondViewport":false}"#) {
            [weak self] result, error in self?.receivedPixels(result, error: error)
        }
    }

    func browser(_ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: Foundation.UUID,
                 quote: Bool, identifier: Int, finalUpdate: Bool) {
        guard phase == .finding, generation == findID, finalUpdate else { return }
        switch findStep {
        case .first:
            guard count == 3, (1...3).contains(activeMatch), !quote else { fail("Unexpected initial Find result"); return }
            firstMatch = activeMatch
            findStep = .next
            browser.findText("WindowNeedle", forward: true, matchCase: false, findNext: true, generation: findID, quote: false)
        case .next:
            guard count == 3, activeMatch == firstMatch % 3 + 1 else { fail("Find Next did not advance"); return }
            findStep = .previous
            browser.findText("WindowNeedle", forward: false, matchCase: false, findNext: true, generation: findID, quote: false)
        case .previous:
            guard count == 3, activeMatch == firstMatch else { fail("Find Previous did not return"); return }
            findStep = .quote
            findID = Foundation.UUID()
            browser.findText("WindowNeedle", forward: true, matchCase: true, findNext: false, generation: findID, quote: true)
        case .quote:
            guard count == 2, quote else { fail("Ask on Page quote search lost case or session"); return }
            browser.stopFinding(false)
            findStep = .missing
            findID = Foundation.UUID()
            browser.findText("CraAbsentNeedle", forward: true, matchCase: true, findNext: false, generation: findID, quote: false)
        case .missing:
            guard count == 0, !quote else { fail("Find returned a stale match"); return }
            browser.stopFinding(true)
            note("PASS Native Chromium Find counted rendered text, moved forward and backward, and isolated quote and stopped sessions")
            capture(browser)
        }
    }

    private func startProfileLoadCheck(engine: HMODULE) -> Bool {
        typealias Reply = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
        typealias Ensure = @convention(c) (UnsafePointer<UInt16>?, UnsafeMutableRawPointer?, Reply?) -> OpaquePointer?
        typealias Release = @convention(c) (OpaquePointer?) -> Void
        let folder = "Profile 1"
        let path = DataFolderPath.craChromiumDirectory.appendingPathComponent(folder, isDirectory: true).path
        guard CraCEFRuntime.loadState(ofProfile: nil) == 2, CraCEFRuntime.loadState(ofProfile: path) == 0,
              let startSymbol = GetProcAddress(engine, "CraEnsureHostedProfileLoaded"),
              let releaseSymbol = GetProcAddress(engine, "CraReleaseHostedProfileLoad") else {
            fail("The default and unopened named profile did not report the expected initial state")
            return false
        }
        CraCEFRuntime.setProfileLoadedHandler { [weak self] added in
            guard let self, URL(fileURLWithPath: added).standardizedFileURL == URL(fileURLWithPath: path).standardizedFileURL else { return }
            guard CraCEFRuntime.loadState(ofProfile: path) == 2 else {
                self.fail("Profile observer ran before preferences became available")
                return
            }
            self.receivedProfile = true
            CraCEFRuntime.setProfileLoadedHandler(nil)
            self.note("PASS Chromium announced the loaded named profile on the Swift UI queue")
        }
        let start = unsafeBitCast(startSymbol, to: Ensure.self)
        let context = Unmanaged.passUnretained(self).toOpaque()
        profileRequest = start(Array(folder.utf16) + [0], context) { context, loaded in
            guard let context else { return }
            let test = Unmanaged<HostedChromiumTest>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard loaded == 1 else { test.fail("Chromium refused the registered named profile"); return }
                test.profileLoadCompleted = true
                DispatchQueue.main.async {
                    guard let module = CraWindowsBrowserHost.chromeModule,
                          let addr = GetProcAddress(module, "CraReleaseHostedProfileLoad") else { return }
                    unsafeBitCast(addr, to: Release.self)(test.profileRequest)
                    test.profileRequest = nil
                }
            }
        }
        guard profileRequest != nil, let second = start(Array(folder.utf16) + [0], nil, { _, _ in }) else {
            fail("Two requests could not share the existing named profile")
            return false
        }
        unsafeBitCast(releaseSymbol, to: Release.self)(second)
        guard CraCEFRuntime.loadState(ofProfile: path) == 1 else {
            fail("Closing one request lost the remaining profile load")
            return false
        }
        note("PASS Pending profile reads stay observable after a concurrent requester closes")
        return true
    }

    #if CRA_VERIFY_HOSTED_PREFERENCES
    private func verifySecureDNS() -> Bool {
        let settings = SecureDNSSetting.shared
        let localProvider = SecureDNSPrefs(mode: "secure", templates: "https://127.0.0.1/dns-query{?dns}")
        switch dnsPhase {
        case .start:
            settings.refresh()
            guard let prefs = settings.prefs, !settings.isManaged, prefs != localProvider else {
                fail("Expected an unmanaged isolated Chromium Local State")
                return false
            }
            originalDNS = prefs
            dnsPhase = .registered
            CraCEFRuntime.setSecureDNSChangeHandler { [weak self] in
                settings.refresh()
                if let prefs = settings.prefs { self?.dnsReports.append(prefs) }
            }
        case .registered:
            guard !dnsReports.isEmpty else { return false }
            guard let originalDNS, dnsReports == [originalDNS], settings.apply(localProvider), settings.prefs == localProvider else {
                fail("The original Secure DNS setting could not read and change Chromium Local State")
                return false
            }
            dnsPhase = .changed
        case .changed:
            guard dnsReports.count > 1 else { return false }
            guard let originalDNS, dnsReports == [originalDNS, localProvider], settings.apply(originalDNS) else {
                fail("Expected one complete change for the secure DNS mode and template")
                return false
            }
            dnsPhase = .restoring
        case .restoring:
            guard dnsReports.count > 2 else { return false }
            guard let originalDNS, dnsReports == [originalDNS, localProvider, originalDNS], settings.prefs == originalDNS else {
                fail("Secure DNS did not restore its original state")
                return false
            }
            CraCEFRuntime.setSecureDNSChangeHandler(nil)
            note("PASS Original Secure DNS setting changed and restored Chromium Local State with one complete notification per change")
            dnsPhase = .complete
            return true
        case .complete:
            return true
        }
        return false
    }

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

    private func viewport(requireGeometry: Bool = true) -> (rect: RECT, detail: String)? {
        guard let handle = host.handle else { return nil }
        let hwnd = handle.assumingMemoryBound(to: HWND__.self)
        let primary = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY))
        guard GetForegroundWindow() == hwnd, !requireGeometry || IsZoomed(hwnd),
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
               !requireGeometry || (abs(rect.left - x) <= 2 && abs(rect.top - y) <= 2 &&
                    abs(rect.right - rect.left - Int32((frame.frame.width * scale).rounded())) <= 2 &&
                    abs(rect.bottom - rect.top - Int32((frame.frame.height * scale).rounded())) <= 2) {
                return (rect, "Viewport client-relative origin \(rect.left - origin.x),\(rect.top - origin.y)")
            }
            child = GetWindow(current, UINT(GW_HWNDNEXT))
        }
        return nil
    }

    #if CRA_INSTALLED_UPGRADE
    private func finishUpgrade() {
        phase = .quitting
        quit()
    }
    #endif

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

    func browserDidOpenUndockedDevTools(_ browser: CraBrowser) {
        if phase == .devTools { devToolsOpened.insert(ObjectIdentifier(browser)) }
    }

    func browserDidCloseDevTools(_ browser: CraBrowser) {
        if phase == .devTools { devToolsClosed.insert(ObjectIdentifier(browser)) }
    }

    func browser(_ browser: CraBrowser, didChangeMediaCapture capturing: Bool) {
        if phase == .pageScript, browser === self.browser, capturing { reportedUserMedia = true }
    }

    #if CRA_VERIFY_PAGE_BACKGROUND
    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String) {
        if browser === self.browser { pageBackgroundProof?.reports.append(hex) }
    }

    #endif
    #if !CRA_INSTALLED_UPGRADE
    func browser(_ browser: CraBrowser, didChangeBlockedPopups ids: [NSNumber], urls: [String]) {
        if browser === self.browser { popupProof?.update(ids: ids, urls: urls) }
    }

    #endif
    func browser(_ browser: CraBrowser, didChangeTitle title: String) {
        if phase == .pageScript, browser === self.browser, title == "Cra command reached the wrong document" {
            scriptChangedWrongDocument = true
        }
        if phase == .linkMenu, browser === self.browser, title == "Cra test link context menu" {
            note("PASS Trusted input reached the loopback link's DOM contextmenu event")
        }
    }
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {}
    func browserDidClose(_ browser: CraBrowser) {}
}
