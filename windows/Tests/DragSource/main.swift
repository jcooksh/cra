import AppKit
import CraCore
import Foundation
import WinSDK

@MainActor
private final class Tile: NSView, NSDraggingSource {
    let ids = [Foundation.UUID(), Foundation.UUID(), Foundation.UUID()]
    var picked: Foundation.UUID { ids[0] }
    private var press: NSEvent?
    private var active: NSDraggingSession?
    var started: [Int] = []
    private let edgePager = SidebarEdgePager()
    var heldPages: [SidebarEdgeDrag.Direction] = []
    private var pagingSequence: Int?
    var moved = 0
    var finishes: [(NSDragOperation, Bool)] = []

    override func mouseDown(with event: NSEvent) {
        MainActor.assumeIsolated { press = event }
    }

    override func mouseDragged(with event: NSEvent) {
        MainActor.assumeIsolated {
            guard active == nil, let press,
                  SidebarRowPress.becomesDrag(from: press.locationInWindow, to: event.locationInWindow),
                  let item = SidebarDropPasteboard.draggingItem(picked) else { return }
            self.press = nil
            active = beginDraggingSession(with: [item], event: press, source: self)
        }
    }

    func owns(_ sequence: Int) -> Bool { active?.draggingSequenceNumber == sequence }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        SidebarDropPasteboard.sourceOperations(context)
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        let sequence = session.draggingSequenceNumber
        started.append(sequence)
        pagingSequence = sequence
        edgePager.anchor = self
        edgePager.onPage = { [weak self] direction in
            guard let self, pagingSequence == sequence,
                  NSEvent.pressedMouseButtons != 0 else { return }
            heldPages.append(direction)
        }
        edgePager.start()
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { moved += 1 }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        edgePager.stop()
        pagingSequence = nil
        finishes.append((operation, session.wasCancelled))
        active = nil
    }
}

@MainActor
private final class Lane: NSView {
    let tile: Tile
    let favorites: Bool
    let duplicate = Foundation.UUID()
    var order: [Foundation.UUID]
    var exits = 0
    var performed: [Int] = []

    init(tile: Tile, favorites: Bool) {
        self.tile = tile
        self.favorites = favorites
        order = tile.ids
        super.init(frame: .zero)
        registerForDraggedTypes([.craSidebarItem])
    }

    required init?(coder: NSCoder) { fatalError("Constructed by the native drag fixture") }

    override var isFlipped: Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { offer(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { offer(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { exits += 1 }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !offer(sender).isEmpty }

    private func offer(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard (sender.draggingSource as? Tile) === tile, sender.draggingDestinationWindow === window,
              tile.owns(sender.draggingSequenceNumber), SidebarDropPasteboard.draggedID(on: sender.draggingPasteboard) == tile.picked
        else { return [] }
        let mask = sender.draggingSourceOperationMask
        if SidebarOptionDrop.copies(allowsCopy: mask.contains(.copy), allowsMove: mask.contains(.move),
                                    draggedIsTab: !favorites, picked: 1, place: .slot) { return .copy }
        return mask.intersection(.move)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let operation = offer(sender)
        guard !operation.isEmpty, let previous = order.firstIndex(of: tile.picked) else { return false }
        performed.append(sender.draggingSequenceNumber)
        if operation == .copy {
            SidebarChildOrder.insertDetached(duplicate, into: &order, at: nil, previousIndex: nil)
        } else {
            var index = order.count
            if favorites {
                let point = convert(sender.draggingLocation, from: nil)
                let layout = FavoritesLayout(count: order.count, width: bounds.width)
                let slot = layout.slot(at: point)
                index = SidebarChildOrder.favoriteInsertionIndex(for: tile.picked, slot: slot,
                                                                visible: order, children: order)
            }
            order.remove(at: previous)
            SidebarChildOrder.insertDetached(tile.picked, into: &order, at: index, previousIndex: previous)
        }
        return true
    }
}

@MainActor
private final class Surface: NSView {
    let tab = Tile(frame: .zero)
    let favorite = Tile(frame: .zero)
    lazy var tabs = Lane(tile: tab, favorites: false)
    lazy var favorites = Lane(tile: favorite, favorites: true)

    override init(frame: NSRect) {
        super.init(frame: frame)
        MainActor.assumeIsolated { [tab, favorite, tabs, favorites].forEach { addSubview($0) } }
    }

    required init?(coder: NSCoder) { fatalError("Constructed by the native drag fixture") }

    override func layout() {
        super.layout()
        MainActor.assumeIsolated {
            let width = bounds.width
            let height = bounds.height
            tab.frame = .init(x: width * 0.06, y: height * 0.60, width: width * 0.17, height: height * 0.30)
            favorite.frame = .init(x: width * 0.06, y: height * 0.12, width: width * 0.17, height: height * 0.30)
            tabs.frame = .init(x: width * 0.38, y: height * 0.60, width: width * 0.36, height: height * 0.30)
            favorites.frame = .init(x: width * 0.27, y: height * 0.12, width: width * 0.26, height: height * 0.30)
        }
    }
}

@MainActor
private final class SourceTest: NSApplicationDelegate {
    let window = NSWindow(contentRect: .init(x: 120, y: 120, width: 820, height: 480),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let surface = Surface(frame: .zero)
    private var driver: Process?
    private var log: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.contentView = surface
        window.title = "Cra AppKit drag source fixture"
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in startDriver() }
    }

    private func startDriver() {
        guard let handle = window.nativeWindowHandle else { finish("missing real source HWND", status: 1); return }
        let process = Process()
        let report = Pipe()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("CraDropSourceTests.exe")
        process.arguments = [String(GetCurrentProcessId()), String(UInt(bitPattern: handle)), "--source"]
        process.standardOutput = report
        process.terminationHandler = { [weak self] process in
            let text = String(decoding: report.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Task { @MainActor in self?.finish(text, status: process.terminationStatus) }
        }
        driver = process
        do { try process.run() }
        catch { finish(String(describing: error), status: 1) }
    }

    private func check(_ passed: Bool, _ message: String) {
        log.append((passed ? "PASS " : "FAIL ") + message)
    }

    private func finish(_ native: String, status: Int32) {
        log += native.split(separator: "\n").map(String.init)
        check(status == 0, "native pointer driver completed all six gestures")
        let tab = surface.tab
        let favorite = surface.favorite
        check(tab.finishes.map(\.0) == [.move, .copy, [], [], []] && favorite.finishes.map(\.0) == [.move],
              "OLE source receives the actual move, Ctrl-copy, Escape and outside effects: \(tab.finishes), \(favorite.finishes)")
        check(tab.finishes.map(\.1) == [false, false, true, false, true] && surface.tabs.exits >= 1,
              "Escape and an ordinary outside release have distinct disposition and Escape exits the hovered destination")
        check(surface.tabs.order == [tab.ids[1], tab.ids[2], tab.ids[0], surface.tabs.duplicate],
              "original sidebar move and copy rules reorder the tab and keep the duplicate")
        check(surface.favorites.order == [favorite.ids[1], favorite.ids[2], favorite.ids[0]],
              "original favorite grid slot resolves to the original store insertion index")
        check(tab.moved > 0 && favorite.moved > 0 && Set(tab.started + favorite.started).count == 6
              && surface.tabs.performed == Array(tab.started.prefix(2)) && surface.favorites.performed == favorite.started,
              "each native gesture keeps the exact local Swift source and unique session through the destination")
        check(tab.heldPages.count >= 2 && tab.heldPages.allSatisfy { $0 == .next } && favorite.heldPages.isEmpty,
              "original edge pager advances repeatedly while the OLE mouse is held still: \(tab.heldPages)")
        window.close()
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
    let test = SourceTest()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
