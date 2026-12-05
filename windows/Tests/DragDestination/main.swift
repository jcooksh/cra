import AppKit
import CraCore
import Foundation
import WinSDK

@MainActor
private final class DropZone: NSView {
    let label: String
    var events: ((String, NSDraggingInfo) -> Void)?

    init(_ label: String, frame: NSRect) {
        self.label = label
        super.init(frame: frame)
        registerForDraggedTypes([.URL, .string, .fileURL, .craSidebarItem])
    }

    required init?(coder: NSCoder) { fatalError("Constructed by the native drop fixture") }

    override var isFlipped: Bool { label == "right" }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        events?("\(label) entered", sender)
        return offer(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { offer(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender { events?("\(label) exited", sender) }
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        events?("\(label) prepare", sender)
        return bounds.contains(convert(sender.draggingLocation, from: nil))
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        events?("\(label) perform", sender)
        return !offer(sender).isEmpty
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender { events?("\(label) conclude", sender) }
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { events?("\(label) ended", sender) }

    private func offer(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from: [.craSidebarItem]) != nil {
            return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy
        }
        return SidebarDropPasteboard.link(on: sender.draggingPasteboard, search: SearchEngine.duckduckgo.searchURL) == nil ? [] : .copy
    }
}

@MainActor
private final class DropSurface: NSView {
    let left = DropZone("left", frame: .zero)
    let right = DropZone("right", frame: .zero)
    private let child = NSView(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        // The left receiver is reached through a nonregistered hit view.
        left.addSubview(child)
        addSubview(left)
        addSubview(right)
    }

    required init?(coder: NSCoder) { fatalError("Constructed by the native drop fixture") }

    override func layout() {
        super.layout()
        let y = bounds.height * 0.12
        let height = bounds.height * 0.76
        left.frame = NSRect(x: bounds.width * 0.26, y: y, width: bounds.width * 0.28, height: height)
        right.frame = NSRect(x: bounds.width * 0.62, y: y, width: bounds.width * 0.31, height: height)
        child.frame = left.bounds
    }
}

@MainActor
private final class DestinationTest: NSApplicationDelegate {
    private struct Event {
        let name: String
        let sequence: Int
        let tab: SidebarLinkDrop.Tab?
        let data: Data?
        let mask: NSDragOperation
        let file: String?
    }

    let window = NSWindow(contentRect: .init(x: 120, y: 120, width: 680, height: 420),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("CraDrop-\(Foundation.UUID())")
    private var source: Process?
    private var events: [Event] = []
    private var log: [String] = []
    private var correctWindow = true
    private var fileItemCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let content = DropSurface(frame: .init(origin: .zero, size: window.frame.size))
        for zone in [content.left, content.right] {
            zone.events = { [weak self] name, sender in self?.record(name, sender: sender) }
        }
        window.contentView = content
        window.title = "Cra OLE drag destination fixture"
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in runSource() }
    }

    private func record(_ name: String, sender: NSDraggingInfo) {
        let board = sender.draggingPasteboard
        correctWindow = correctWindow && sender.draggingDestinationWindow === window && sender.draggingSource == nil
        if name.hasSuffix(" perform"), board.availableType(from: [.fileURL]) != nil {
            sender.enumerateDraggingItems(options: [], for: nil, classes: [NSURL.self],
                                          searchOptions: [.urlReadingFileURLsOnly: true]) { item, _, _ in
                if let url = item.item as? NSURL, url.isFileURL { fileItemCount += 1 }
            }
        }
        events.append(Event(name: name, sequence: sender.draggingSequenceNumber,
                            tab: SidebarDropPasteboard.link(on: board, search: SearchEngine.duckduckgo.searchURL),
                            data: board.data(forType: .craSidebarItem), mask: sender.draggingSourceOperationMask,
                            file: board.string(forType: .fileURL)))
    }

    private func runSource() {
        guard let handle = window.nativeWindowHandle else { finish("missing real target HWND", status: 1); return }
        let file = scratch.appendingPathComponent("Native drag file.txt")
        let source = Process()
        let report = Pipe()
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
            try Data("isolated native drag fixture".utf8).write(to: file)
            source.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
                .appendingPathComponent("CraDropSourceTests.exe")
            source.arguments = [String(GetCurrentProcessId()), String(UInt(bitPattern: handle)), file.path]
            source.standardOutput = report
            source.terminationHandler = { [weak self] process in
                let text = String(decoding: report.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                Task { @MainActor in self?.finish(text, status: process.terminationStatus) }
            }
            self.source = source
            try source.run()
        } catch { finish(String(describing: error), status: 1) }
    }

    private func check(_ passed: Bool, _ message: String) {
        log.append((passed ? "PASS " : "FAIL ") + message)
    }

    private func finish(_ native: String, status: Int32) {
        log += native.split(separator: "\n").map(String.init)
        check(status == 0, "separate native source completed five real OLE drags")
        let drops = events.filter { $0.name.hasSuffix(" perform") }
        let link = "https://example.invalid/sidebar"
        if let first = drops.first {
            let sequence = events.filter { $0.sequence == first.sequence }.map(\.name)
            check(sequence == ["left entered", "left exited", "right entered", "right prepare", "right perform",
                               "right conclude", "right ended"],
                  "crossing child targets leaves and enters once with the same drag identity")
            check(first.tab == .init(url: link, title: "Original Cra link"),
                  "the original sidebar parser reads the real OLE URL and title")
        } else {
            check(false, "the native URL drag delivered to a child target")
        }
        check(drops.contains { $0.tab?.url == SearchEngine.duckduckgo.searchURL("Cra sidebar words") },
              "the original sidebar parser searches for dropped native Unicode text")
        check(drops.contains { $0.file?.hasSuffix("/Native%20drag%20file.txt") == true && $0.tab?.url == $0.file }
              && fileItemCount == 1, "native CF_HDROP produces a real file URL with item enumeration")
        let row = drops.first { $0.data != nil }
        check(row?.data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: String] }?["id"]
                == "52EF4B08-5C28-435F-8CE2-94833072AF89" && row?.tab == nil && row?.mask == .copy,
              "the original sidebar destination keeps the private row identity and Ctrl restricts effects to copy")
        let cancelled = events.filter { $0.tab?.url == "https://example.invalid/cancelled" }
        check(cancelled.map(\.name) == ["left entered", "left exited"] && drops.count == 4,
              "Escape leaves the hovered destination and never prepares or performs a drop")
        check(correctWindow && Set(drops.map(\.sequence)).count == drops.count,
              "each OLE drag reports the actual destination window and an independent sequence")
        window.close()
        try? FileManager.default.removeItem(at: scratch)
        let success = !log.contains { $0.hasPrefix("FAIL") }
        if success { log.append("PASS framework integration finished") }
        let report = log.joined(separator: "\n") + "\n"
        print(report)
        if let index = CommandLine.arguments.firstIndex(of: "--result"), index + 1 < CommandLine.arguments.count {
            try? report.write(toFile: CommandLine.arguments[index + 1], atomically: true, encoding: .utf8)
        }
        exit(success ? 0 : 1)
    }
}

MainActor.assumeIsolated {
    let test = DestinationTest()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
