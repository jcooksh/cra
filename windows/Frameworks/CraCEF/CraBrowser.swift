#if os(Windows)
import AppKit
import CraCefTransport
import Foundation

@MainActor
public protocol CraBrowserDelegate: AnyObject {
    func browser(_ browser: CraBrowser, didChangeTitle title: String)
    func browser(_ browser: CraBrowser, didChangeURL url: String)
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool)
    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool)
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int)
    func browser(_ browser: CraBrowser, didFailLoadingURL url: String, errorCode: Int)
    func browserDidClose(_ browser: CraBrowser)
}

private struct PageEvent: Decodable {
    let kind: String
    let value: String?
    let status: Int?
    let loading: Bool?
    let back: Bool?
    let forward: Bool?
    let first: Bool?
}

private struct PageCommand: Encodable {
    let kind: String
    var url: String?
    var width: Int?
    var height: Int?
    var visible: Bool?
}

private struct PagePixels {
    let width: Int
    let height: Int
    let data: Data
}

private final class PageTransport {
    private let frame: OpaquePointer
    private let process: OpaquePointer
    private var sequence: UInt64 = 0

    init?(helper: URL, directory: URL, port: UInt16) {
        let key = Array(UUID().uuidString.utf16) + [0]
        let executable = Array(helper.path.utf16) + [0]
        let scratch = Array(directory.path.utf16) + [0]
        guard let frame = key.withUnsafeBufferPointer({ craCefFrameCreate($0.baseAddress) }) else { return nil }
        let child = executable.withUnsafeBufferPointer { helper in
            scratch.withUnsafeBufferPointer { directory in
                key.withUnsafeBufferPointer { name in
                    craCefProcessStart(helper.baseAddress, directory.baseAddress, name.baseAddress, port)
                }
            }
        }
        guard let child else { craCefFrameRelease(frame); return nil }
        self.frame = frame
        process = child
    }

    deinit {
        craCefProcessRelease(process)
        craCefFrameRelease(frame)
    }

    var isRunning: Bool { craCefProcessIsRunning(process) != 0 }
    func clearStartupTimeout() { craCefProcessSetTimeout(process, 0) }
    func armCloseTimeout() { craCefProcessSetTimeout(process, 5000) }

    func latestPixels() -> PagePixels? {
        var snapshot = CraCefFrameSnapshot()
        guard craCefFrameRead(frame, sequence, &snapshot) != 0, let pixels = snapshot.pixels else { return nil }
        sequence = snapshot.sequence
        let width = Int(snapshot.width), height = Int(snapshot.height)
        return PagePixels(width: width, height: height,
                          data: Data(bytesNoCopy: pixels, count: width * height * 4, deallocator: .free))
    }
}

@MainActor
private enum PageProbe {
    struct Configuration {
        let helper: URL
        let root: URL
        let port: UInt16

        func owns(_ path: String?) -> Bool {
            guard let path else { return true }
            return URL(fileURLWithPath: path).standardizedFileURL.path == root.standardizedFileURL.path
        }
    }

    static var configuration: Configuration?
    static var running: [ObjectIdentifier: CraBrowser] = [:]
}

extension CraCEFRuntime {
    /// Supplies an owned scratch location and the owned local HTTP fixture.
    public static func configureIsolatedPages(helper: URL, profile: URL, fixturePort: UInt16) {
        precondition(PageProbe.running.isEmpty)
        PageProbe.configuration = .init(helper: helper, root: profile, port: fixturePort)
    }

    public static func supportsSparePages() -> Bool { PageProbe.configuration != nil }

    /// Deliver CEF notifications during the Windows host's main-thread tick.
    public static func pumpIsolatedPages() {
        for browser in Array(PageProbe.running.values) { browser.pump() }
    }
}

@MainActor
public final class CraBrowser: NSObject {
    public weak var delegate: CraBrowserDelegate?
    public let profilePath: String?
    public var containerView: NSView { view }
    public private(set) var currentURL = ""
    public private(set) var currentTitle = ""
    public private(set) var isLoading = false
    public private(set) var hasCommittedLoad = false
    public private(set) var navigatingURL: String?
    public private(set) var navigationStarts = 0
    public private(set) var canGoBack = false
    public private(set) var canGoForward = false
    public private(set) var isCreated = false
    public private(set) var isClosed = false
    public private(set) var isSpare: Bool
    public private(set) var testedEngineVersion: String?
    public private(set) var testedNativeClose = false
    public var hasExitedProbeProcess: Bool { transport == nil }
    public var userInfo: Any?

    private let view: WindowsPageView
    private var transport: PageTransport?
    private var directory: URL?
    private var sequence = 0
    private var lastSize: ViewSize?
    private var requestedURL: String?
    private var closing = false
    private var lastFinish: (url: String, status: Int)?

    private struct ViewSize: Equatable {
        let width: Int
        let height: Int
        let visible: Bool
    }

    public convenience init(spareWithFrame frame: NSRect, profilePath: String?) {
        self.init(frame: frame, url: nil, delegate: nil, profilePath: profilePath, spare: true)
    }

    public convenience init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?) {
        self.init(frame: frame, url: url, delegate: delegate, profilePath: nil, spare: false)
    }

    private init(frame: NSRect, url: String?, delegate: CraBrowserDelegate?, profilePath: String?, spare: Bool) {
        view = WindowsPageView(frame: frame)
        self.delegate = delegate
        self.profilePath = profilePath
        requestedURL = url
        isSpare = spare
        super.init()
        if spare || url != nil { start() }
    }

    public func takeSpare(withURL url: String, history: [String: Any]?) {
        guard isSpare, isCreated, !isClosed else { return }
        isSpare = false
        loadURL(url)
    }

    public func loadURL(_ url: String) {
        guard !isClosed, !closing, !isSpare else { return }
        requestedURL = url
        if transport == nil { start() }
        if isCreated { navigate() }
    }

    public func goBack() { send(.init(kind: "back")) }
    public func goForward() { send(.init(kind: "forward")) }
    public func reload() { send(.init(kind: "reload")) }
    public func reloadIgnoringCache() { send(.init(kind: "reloadIgnoringCache")) }
    public func stopLoading() { send(.init(kind: "stop")) }

    public func close() {
        guard !closing, !isClosed else { return }
        closing = true
        if let transport {
            transport.armCloseTimeout()
            send(.init(kind: "close"))
        } else {
            finishClose()
        }
    }

    private func start() {
        guard let config = PageProbe.configuration, config.owns(profilePath) else { finishClose(); return }
        let folder = config.root.appendingPathComponent("Page-\(UUID().uuidString)", isDirectory: true)
        let files = FileManager.default
        directory = folder
        do {
            for component in ["commands", "events", "profile"] {
                try files.createDirectory(at: folder.appendingPathComponent(component), withIntermediateDirectories: true)
            }
            guard let child = PageTransport(helper: config.helper, directory: folder, port: config.port) else {
                finishClose()
                return
            }
            transport = child
            PageProbe.running[ObjectIdentifier(self)] = self
        } catch { finishClose() }
    }

    private func send(_ command: PageCommand) {
        guard let directory, transport?.isRunning == true else { return }
        sequence += 1
        let name = String(format: "%012d.json", sequence)
        let destination = directory.appendingPathComponent("commands").appendingPathComponent(name)
        try? JSONEncoder().encode(command).write(to: destination, options: .atomic)
    }

    private func navigate() {
        guard let url = requestedURL else { return }
        requestedURL = nil
        send(.init(kind: "load", url: url))
    }

    fileprivate func pump() {
        guard let directory else { return }
        let files = FileManager.default
        let events = directory.appendingPathComponent("events", isDirectory: true)
        let pending = (try? files.contentsOfDirectory(at: events, includingPropertiesForKeys: nil)) ?? []
        for path in pending.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: path), let event = try? JSONDecoder().decode(PageEvent.self, from: data) else { continue }
            try? files.removeItem(at: path)
            receive(event)
        }
        if isCreated && !isClosed && !closing {
            if let pixels = transport?.latestPixels() { view.setPixels(pixels) }
            let size = ViewSize(width: Int(min(CGFloat(CraCefFrameMaxWidth), max(1, view.bounds.width.rounded()))),
                                height: Int(min(CGFloat(CraCefFrameMaxHeight), max(1, view.bounds.height.rounded()))),
                                visible: !isSpare && view.window?.isVisible == true && !view.isHiddenOrHasHiddenAncestor)
            if lastSize != size {
                lastSize = size
                send(.init(kind: "size", width: size.width, height: size.height, visible: size.visible))
            }
        }
        if transport?.isRunning != true { finishClose() }
    }

    private func receive(_ state: PageEvent) {
        let value = state.value ?? ""
        switch state.kind {
        case "created":
            testedEngineVersion = state.value
            isCreated = true
            if !closing {
                transport?.clearStartupTimeout()
                navigate()
            }
        case "closed":
            testedNativeClose = true
            if !closing { transport?.armCloseTimeout() }
            reportClose()
        case "navigate":
            navigatingURL = value
            if hasCommittedLoad {
                hasCommittedLoad = false
                delegate?.browser(self, didChangeCommittedLoad: false)
            }
            if state.first == true {
                navigationStarts += 1
                // Taking a spare can replace its blank document during one continuous CEF loading
                // interval. OnBeforeBrowse still identifies the new main-frame navigation.
                if !isLoading && !isSpare {
                    isLoading = true
                    delegate?.browser(self, didChangeLoading: true, canGoBack: canGoBack, canGoForward: canGoForward)
                }
            }
        case "title":
            currentTitle = value
            delegate?.browser(self, didChangeTitle: value)
            reportFinish()
        case "url":
            currentURL = value
            delegate?.browser(self, didChangeURL: value)
        case "loading":
            if isSpare { return }
            isLoading = state.loading == true
            canGoBack = state.back == true
            canGoForward = state.forward == true
            delegate?.browser(self, didChangeLoading: isLoading, canGoBack: canGoBack, canGoForward: canGoForward)
            if !isLoading { reportFinish() }
        case "commit":
            hasCommittedLoad = true
            currentTitle = ""
            delegate?.browser(self, didChangeCommittedLoad: true)
        case "finish":
            lastFinish = (value, state.status ?? 0)
            if !currentTitle.isEmpty { reportFinish() }
        case "error":
            delegate?.browser(self, didFailLoadingURL: value, errorCode: state.status ?? 0)
        default: break
        }
    }

    private func reportFinish() {
        guard let lastFinish else { return }
        self.lastFinish = nil
        delegate?.browser(self, didFinishLoadingURL: lastFinish.url, title: currentTitle, statusCode: lastFinish.status)
    }

    private func reportClose() {
        guard !isClosed else { return }
        isClosed = true
        view.setPixels(nil)
        delegate?.browserDidClose(self)
    }

    private func finishClose() {
        reportClose()
        transport = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        PageProbe.running.removeValue(forKey: ObjectIdentifier(self))
    }
}

private final class WindowsPageView: NSView {
    private var pixels: PagePixels?

    @MainActor
    func setPixels(_ frame: PagePixels?) {
        pixels = frame
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pixels else { return }
        NSGraphicsContext.current?.cgContext.drawWindowsBGRA(pixels.data, width: pixels.width, height: pixels.height, in: bounds)
    }
}
#endif
