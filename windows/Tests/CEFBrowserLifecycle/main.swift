import AppKit
import CraCEF
import CraCefFixture
import CraCefTransport
import Foundation
import FrameworkTestSupport

@MainActor
private final class BrowserLifecycleTest: CraBrowserDelegate {
    private enum Phase { case reserve, adopt, firstPage, secondPage, visible, closing, deadline, done }

    private let window = NSWindow()
    private let content = NSView()
    private lazy var native = PlatformWindow(window: window)
    private let clock = ManualScheduler()
    private let helper: URL
    private let receipt: URL?
    private let started = ProcessInfo.processInfo.systemUptime
    private var foregroundSince: TimeInterval?
    private var visibleSince: TimeInterval?
    private var phase = Phase.reserve
    private var browser: CraBrowser?
    private var scratch: URL?
    private var deadlineChild: OpaquePointer?
    private var deadlineSignal: URL?
    private var origin = ""
    private var transcript: [String] = []
    private var title = ""
    private var loaded: (url: String, title: String, status: Int)?
    private var startedLoading = false
    private var committed = false
    private var observedClosed = false
    private var firstPaint = false
    private var secondPaint = false
    private var success = false

    init(helper: URL, receipt: URL?) {
        self.helper = helper
        self.receipt = receipt
    }

    func run() -> Bool {
        var port: UInt16 = 0
        guard let server = craCefFixtureStart(&port), port != 0 else {
            finish(error: "Couldn't open the disposable HTTP page fixture")
            return false
        }
        defer { craCefFixtureStop(server) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-CEF-page-\(UUID().uuidString)", isDirectory: true)
        self.scratch = scratch
        defer { try? FileManager.default.removeItem(at: scratch) }
        CraCEFRuntime.configureIsolatedPages(helper: helper, profile: scratch, fixturePort: port)
        origin = "http://cra-cef-fixture.test:\(port)"
        window.contentView = content
        native.didResize = { [unowned self] _ in place() }
        native.didPaint = { [unowned self] dc in inspect(dc) }
        native.didTick = { [unowned self] in tick() }
        guard native.open(title: "Cra original SparePages and CEF page", maximized: true) else {
            finish(error: "Couldn't open the Windows page test")
            return false
        }
        native.setTimer(milliseconds: 70)
        let status = PlatformWindow.run()
        if phase != .done { finish(error: "The Windows page test closed before verification") }
        return status == 0 && success
    }

    private func place() {
        browser?.containerView.frame = content.bounds.insetBy(dx: 32, dy: 68)
    }

    private func inspect(_ dc: UnsafeMutableRawPointer) {
        let heading = phase == .visible ? "Cra CEF page verified" : "Checking Cra’s original SparePages lifecycle"
        (Array(heading.utf16) + [0]).withUnsafeBufferPointer {
            testDrawText(dc, $0.baseAddress, Int32(32 * native.scale), Int32(18 * native.scale), Int32(24 * native.scale))
        }
        guard let frame = browser?.containerView.frame else { return }
        // The fixture places a CSS color block at 72–97% across and 71–95% down.
        let x = Int32(((frame.minX + frame.width * 0.85) * native.scale).rounded())
        let y = Int32(((native.size.height - frame.maxY + frame.height * 0.85) * native.scale).rounded())
        let rgb = testReadPixel(dc, x, y)
        firstPaint = firstPaint || rgb == 0x19AA74
        secondPaint = secondPaint || rgb == 0xD97430
    }

    private func tick() {
        guard phase != .done, let handle = native.handle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - started < 39 else {
            let finished = loaded.map { "\($0.status) \($0.url) title '\($0.title)'" } ?? "none"
            finish(error: "Timed out during \(phase). Title '\(title)', finish \(finished), " +
                "current URL '\(browser?.currentURL ?? "")', navigating '\(browser?.navigatingURL ?? "")', " +
                "starts \(browser?.navigationStarts ?? 0), started loading \(startedLoading), committed \(committed), " +
                "spare \(browser?.isSpare == true), painted \(firstPaint)/\(secondPaint).")
            return
        }
        CraCEFRuntime.pumpIsolatedPages()
        let foreground = testWindowIsVisibleOnPrimary(handle) != 0 && testIsForeground(handle) != 0
        if phase == .reserve && !foreground { foregroundSince = nil; return }
        guard foreground else { finish(error: "The page test lost the maximized foreground window on the primary monitor"); return }

        let spares = SparePages.shared
        switch phase {
        case .reserve:
            if foregroundSince == nil { foregroundSince = now }
            guard let foregroundSince, now - foregroundSince >= 3 else { return }
            spares.refill(profilePath: nil, frame: content.bounds, clock: clock)
            spares.refill(profilePath: nil, frame: content.bounds, clock: clock)
            guard clock.pendingCount == 1, spares.take(profilePath: nil) == nil else {
                finish(error: "Original SparePages scheduled more than one browser or offered it before creation")
                return
            }
            transcript.append("PASS original SparePages queued one deferred browser for its profile")
            clock.advance(by: SparePage.refillDelay)
            phase = .adopt
        case .adopt:
            guard let spare = spares.take(profilePath: nil) else { return }
            guard spare.isCreated, spare.isSpare, !spare.isClosed, spare.currentURL.isEmpty,
                  spare.testedEngineVersion == "156.0.8078.96", spares.take(profilePath: nil) == nil else {
                finish(error: "Original SparePages didn't hand over the created, hidden CEF browser exactly once")
                return
            }
            transcript.append("PASS original SparePages took the same ready sandboxed CEF Chromium 156.0.8078.96 browser once")
            browser = spare
            spare.delegate = self
            content.addSubview(spare.containerView)
            place()
            spare.takeSpare(withURL: origin + "/browser", history: nil)
            phase = .firstPage
        case .firstPage:
            guard let browser, !browser.isSpare, startedLoading, committed, firstPaint,
                  title == "Cra CEF rendered document", loaded?.url == origin + "/browser", loaded?.status == 200,
                  loaded?.title == title, browser.currentURL == loaded?.url else { return }
            transcript.append("PASS the adopted browser ran the page script, delivered the title and HTTP status, and painted Chromium CSS pixels")
            browser.loadURL(origin + "/browser-next")
            phase = .secondPage
        case .secondPage:
            guard let browser, secondPaint, title == "Cra CEF next document",
                  loaded?.url == origin + "/browser-next", loaded?.status == 200, loaded?.title == title,
                  browser.currentURL == loaded?.url, browser.navigationStarts == 2, browser.canGoBack else { return }
            guard let scratch, let paths = FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: nil),
                  !paths.contains(where: { ($0 as? URL)?.pathExtension.lowercased() == "bgra" }) else {
                finish(error: "The CEF probe left a BGRA frame file in its scratch area")
                return
            }
            transcript.append("PASS loadURL navigated the same CEF browser, retained back history, and painted the next document")
            transcript.append("PASS both documents painted from shared memory without a scratch BGRA file")
            phase = .visible
            visibleSince = now
            native.invalidate()
        case .visible:
            guard let visibleSince, now - visibleSince >= 3 else { return }
            browser?.close()
            phase = .closing
        case .closing:
            guard browser?.isClosed == true, observedClosed, browser?.hasExitedProbeProcess == true else { return }
            guard browser?.testedNativeClose == true else {
                finish(error: "The child exited without reporting CEF's OnBeforeClose callback")
                return
            }
            transcript.append("PASS close delivered browserDidClose after the real CEF browser lifecycle ended")
            checkDeadline()
        case .deadline:
            guard let deadlineSignal, FileManager.default.fileExists(atPath: deadlineSignal.path),
                  let deadlineChild else { return }
            craCefProcessSetTimeout(deadlineChild, 180)
            // While this UI thread is deliberately asleep, the Windows timer has to terminate the job.
            Thread.sleep(forTimeInterval: 0.85)
            guard craCefProcessIsRunning(deadlineChild) == 0 else {
                finish(error: "The native close watchdog did not stop an owned child while the UI thread was blocked")
                return
            }
            transcript.append("PASS the native process job terminated an owned stalled child while the UI thread was blocked")
            finish(error: nil)
        case .done: break
        }
    }

    private func checkDeadline() {
        guard let scratch else { finish(error: "Missing the isolated watchdog scratch directory"); return }
        let directory = scratch.appendingPathComponent("watchdog child", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { finish(error: "Couldn't create the disposable watchdog directory"); return }
        let exe = Array(URL(fileURLWithPath: CommandLine.arguments[0]).path.utf16) + [0]
        let path = Array(directory.path.utf16) + [0]
        let key = Array(UUID().uuidString.utf16) + [0]
        deadlineChild = exe.withUnsafeBufferPointer { exe in
            path.withUnsafeBufferPointer { path in
                key.withUnsafeBufferPointer { key in
                    craCefProcessStart(exe.baseAddress, path.baseAddress, key.baseAddress, 1)
                }
            }
        }
        guard deadlineChild != nil else { finish(error: "Couldn't start the owned watchdog test child"); return }
        deadlineSignal = directory.appendingPathComponent("ready")
        phase = .deadline
    }

    private func finish(error: String?) {
        guard phase != .done else { return }
        phase = .done
        if let deadlineChild {
            craCefProcessRelease(deadlineChild)
            self.deadlineChild = nil
        }
        SparePages.shared.dropAll()
        if let error {
            transcript.append("FAIL " + error)
            browser?.close()
        } else {
            transcript.append("PASS isolated CEF browser lifecycle finished")
            transcript.append("PASS framework integration finished")
            success = true
        }
        transcript.forEach { print($0) }
        if let receipt {
            do { try (transcript.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8) }
            catch { success = false; print("FAIL could not write the CEF page receipt") }
        }
        native.close()
    }

    func browser(_ browser: CraBrowser, didChangeTitle title: String) { self.title = title }
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        startedLoading = startedLoading || loading
    }
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) { self.committed = committed }
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        loaded = (url, title, statusCode)
    }
    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int) {
        finish(error: "CEF reported load failure \(errorCode) for \(url)")
    }
    func browserDidClose(_ browser: CraBrowser) { observedClosed = true }
}

@main
private struct Main {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--cra-fixture-port=1"),
           let argument = args.first(where: { $0.hasPrefix("--cra-page=") }) {
            let directory = URL(fileURLWithPath: String(argument.dropFirst("--cra-page=".count)), isDirectory: true)
            do { try Data().write(to: directory.appendingPathComponent("ready"), options: .atomic) }
            catch { exit(1) }
            Thread.sleep(forTimeInterval: 30)
            exit(0)
        }
        func argument(_ flag: String) -> URL? {
            guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
            return URL(fileURLWithPath: args[i + 1])
        }
        let helper = argument("--cef-helper")
            ?? URL(fileURLWithPath: args[0]).deletingLastPathComponent().appendingPathComponent("cef/CraCefPage.exe")
        exit(BrowserLifecycleTest(helper: helper, receipt: argument("--result")).run() ? 0 : 1)
    }
}
