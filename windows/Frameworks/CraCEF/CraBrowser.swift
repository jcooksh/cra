import AppKit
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
    public var hasExitedProbeProcess: Bool { process == nil }
    public var userInfo: Any?

    private let view: WindowsPageView
    private var process: Process?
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
        if process == nil { start() }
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
        if process == nil { finishClose() }
        else { send(.init(kind: "close")) }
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
            let child = Process()
            child.executableURL = config.helper
            child.currentDirectoryURL = config.helper.deletingLastPathComponent()
            child.arguments = ["--cra-page=\(folder.path)", "--cra-fixture-port=\(config.port)"]
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try child.run()
            process = child
            PageProbe.running[ObjectIdentifier(self)] = self
        } catch { finishClose() }
    }

    private func send(_ command: PageCommand) {
        guard let directory, process?.isRunning == true else { return }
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
        var repaint = false
        for path in pending.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: path), let event = try? JSONDecoder().decode(PageEvent.self, from: data) else { continue }
            try? files.removeItem(at: path)
            if event.kind == "paint" { repaint = true }
            else { receive(event) }
        }
        if repaint, let data = try? Data(contentsOf: directory.appendingPathComponent("page.bgra")) { view.setFrameData(data) }
        if isCreated && !isClosed && !closing {
            let size = ViewSize(width: Int(min(1600, max(1, view.bounds.width.rounded()))),
                                height: Int(min(1000, max(1, view.bounds.height.rounded()))),
                                visible: !isSpare && view.window?.isVisible == true && !view.isHiddenOrHasHiddenAncestor)
            if lastSize != size {
                lastSize = size
                send(.init(kind: "size", width: size.width, height: size.height, visible: size.visible))
            }
        }
        if process?.isRunning != true { finishClose() }
    }

    private func receive(_ state: PageEvent) {
        let value = state.value ?? ""
        switch state.kind {
        case "created":
            testedEngineVersion = state.value
            isCreated = true
            if !closing { navigate() }
        case "closed":
            testedNativeClose = true
            reportClose()
        case "navigate":
            navigatingURL = value
            if state.first == true { navigationStarts += 1 }
            if hasCommittedLoad {
                hasCommittedLoad = false
                delegate?.browser(self, didChangeCommittedLoad: false)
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
        view.setFrameData(nil)
        delegate?.browserDidClose(self)
    }

    private func finishClose() {
        reportClose()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        process = nil
        PageProbe.running.removeValue(forKey: ObjectIdentifier(self))
    }
}

private final class WindowsPageView: NSView {
    private var frameData: Data?

    @MainActor
    func setFrameData(_ data: Data?) {
        frameData = data
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let frameData, frameData.count >= 8 else { return }
        let width = frameData.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self).littleEndian) }
        let height = frameData.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 4, as: Int32.self).littleEndian) }
        guard (1...1600).contains(width), (1...1000).contains(height),
              frameData.count == 8 + 4 * width * height else { return }
        #if os(Windows)
        NSGraphicsContext.current?.cgContext.drawWindowsBGRA(frameData.dropFirst(8), width: width, height: height, in: bounds)
        #endif
    }
}
