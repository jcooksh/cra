import Foundation
import WinHost

@MainActor
final class WindowInputBlocks {
    private struct Block {
        let window: NSWindow
        let handle: UnsafeMutableRawPointer
    }
    private var blocks: [ObjectIdentifier: Block] = [:]

    func reconcile(with windows: [NSWindow]) {
        let target = Set(windows.map(ObjectIdentifier.init))
        for window in windows {
            let id = ObjectIdentifier(window)
            guard let handle = window.nativeWindowHandle, blocks[id]?.handle != handle else { continue }
            blocks[id] = Block(window: window, handle: handle)
            if craBlockWindowInput(handle) == 0, blocks[id]?.handle == handle {
                blocks.removeValue(forKey: id)
            }
        }
        for (id, block) in blocks where !target.contains(id) || block.window.nativeWindowHandle != block.handle {
            blocks.removeValue(forKey: id)
            if block.window.nativeWindowHandle == block.handle { craUnblockWindowInput(block.handle) }
        }
    }
}

@MainActor
final class ModalWindowSession {
    let window: NSWindow
    weak var previousKey: NSWindow?
    var response: NSApplication.ModalResponse?
    var restoreFocus = false

    init(window: NSWindow, previousKey: NSWindow?) {
        self.window = window
        self.previousKey = previousKey
    }
}

struct WindowSheetPresentation {
    let sheet: NSWindow
    let completion: (@MainActor (NSApplication.ModalResponse) -> Void)?
}

public extension NSApplication {
    struct ModalResponse: RawRepresentable, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let cancel = Self(rawValue: 0)
        public static let OK = Self(rawValue: 1)
        public static let stop = Self(rawValue: -1000)
        public static let abort = Self(rawValue: -1001)
        public static let alertFirstButtonReturn = Self(rawValue: 1000)
        public static let alertSecondButtonReturn = Self(rawValue: 1001)
        public static let alertThirdButtonReturn = Self(rawValue: 1002)
    }

    var modalWindow: NSWindow? { modalSessions.last?.window }

    func runModal(for window: NSWindow) -> ModalResponse {
        guard !modalSessions.contains(where: { $0.window === window }) else { return .abort }
        let previous = keyWindow === window ? (window.sheetParent ?? window.parent ?? mainWindow) : keyWindow
        let session = ModalWindowSession(window: window, previousKey: previous === window ? nil : previous)
        modalSessions.append(session)
        if let panel = window as? NSPanel { panel.platformHost?.configure(panel: panel) }
        refreshWindowModality()
        window.makeKeyAndOrderFront(nil)
        if window.isVisible { _ = PlatformWindow.runModal() }
        let restoreFocus = session.restoreFocus || keyWindow?.belongsToModalGroup(of: window) == true
        modalSessions.removeLast()
        if let panel = window as? NSPanel { panel.platformHost?.configure(panel: panel) }
        refreshWindowModality()
        if restoreFocus { session.previousKey?.makeKey() }
        return session.response ?? .abort
    }

    func stopModal() { stopModal(withCode: .stop) }

    func stopModal(withCode code: ModalResponse) {
        if let session = modalSessions.last, session.response == nil { session.response = code }
    }

    func abortModal() { stopModal(withCode: .abort) }
}

extension NSApplication {
    func refreshWindowModality() {
        let openWindows = windows
        if let modalWindow {
            modalInputBlocks.reconcile(with: openWindows.filter { !$0.belongsToModalGroup(of: modalWindow) })
        } else {
            modalInputBlocks.reconcile(with: [])
        }
        for owner in openWindows {
            guard let sheet = owner.attachedSheet else { continue }
            owner.sheetInputBlocks?.reconcile(with: openWindows.filter {
                $0.belongsToModalGroup(of: owner) && !$0.belongsToModalGroup(of: sheet)
            })
        }
    }

    func rememberModalFocus(_ window: NSWindow) {
        if keyWindow?.belongsToModalGroup(of: window) == true {
            modalSessions.first { $0.window === window }?.restoreFocus = true
        }
    }

    func retireModalWindow(_ window: NSWindow) {
        rememberModalFocus(window)
        if let session = modalSessions.first(where: { $0.window === window }), session.response == nil {
            session.response = .abort
        }
    }
}

extension NSWindow {
    func belongsToModalGroup(of root: NSWindow) -> Bool {
        var window: NSWindow? = self
        while let current = window {
            if current === root { return true }
            window = current.modalRelationshipParent
        }
        return false
    }
}

public extension NSWindow {
    var attachedSheet: NSWindow? { activeSheetPresentation?.sheet }
    var sheets: [NSWindow] {
        (attachedSheet.map { [$0] } ?? []) + pendingSheetPresentations.map(\.sheet)
    }

    @MainActor
    func beginSheet(_ sheet: NSWindow, completionHandler: (@MainActor (NSApplication.ModalResponse) -> Void)? = nil) {
        guard !closingAttachment, !sheet.closingAttachment, sheet.sheetParent == nil,
              !belongsToModalGroup(of: sheet) else {
            completionHandler?(.abort)
            return
        }
        sheet.sheetParent = self
        pendingSheetPresentations.append(WindowSheetPresentation(sheet: sheet, completion: completionHandler))
        presentNextSheet()
    }

    @MainActor
    func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse = .stop) {
        guard sheet.sheetParent === self else { return }
        if let index = pendingSheetPresentations.firstIndex(where: { $0.sheet === sheet }) {
            let pending = pendingSheetPresentations.remove(at: index)
            sheet.sheetParent = nil
            pending.completion?(returnCode)
            return
        }
        guard let presentation = activeSheetPresentation, presentation.sheet === sheet else { return }

        let app = NSApplication.shared
        let restoreFocus = app.keyWindow?.belongsToModalGroup(of: sheet) == true
        app.rememberModalFocus(sheet)
        activeSheetPresentation = nil
        sheet.sheetParent = nil
        removeChildWindow(sheet)
        sheet.platformHost?.hide()
        sheetInputBlocks?.reconcile(with: [])
        sheetInputBlocks = nil
        if restoreFocus && !closingAttachment { makeKey() }
        presentation.completion?(returnCode)
        presentNextSheet()
    }
}

extension NSWindow {
    @MainActor
    private func presentNextSheet() {
        guard !closingAttachment, activeSheetPresentation == nil, !pendingSheetPresentations.isEmpty else { return }
        let presentation = pendingSheetPresentations.removeFirst()
        let sheet = presentation.sheet
        activeSheetPresentation = presentation
        sheet.isSheet = true
        sheetInputBlocks = WindowInputBlocks()
        if !sheet.frame.isEmpty, !frame.isEmpty {
            sheet.setFrameOrigin(NSPoint(x: frame.midX - sheet.frame.width / 2, y: frame.maxY - sheet.frame.height))
        }
        addChildWindow(sheet, ordered: .above)
        if isVisible {
            sheet.makeKeyAndOrderFront(nil)
            if sheet.nativeWindowHandle == nil {
                endSheet(sheet, returnCode: .abort)
                return
            }
        }
        NSApplication.shared.refreshWindowModality()
    }

    @MainActor
    func endWindowModality() {
        if let sheetParent { sheetParent.endSheet(self, returnCode: .cancel) }
        for sheet in pendingSheetPresentations.map(\.sheet) { endSheet(sheet, returnCode: .cancel) }
        if let attachedSheet { endSheet(attachedSheet, returnCode: .cancel) }
        NSApplication.shared.retireModalWindow(self)
    }
}
