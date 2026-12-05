#if os(Windows)
import Foundation
import WinHost
import WinSDK

public struct NSDragOperation: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let copy = Self(rawValue: 1 << 0)
    public static let link = Self(rawValue: 1 << 1)
    public static let generic = Self(rawValue: 1 << 2)
    public static let `private` = Self(rawValue: 1 << 3)
    public static let move = Self(rawValue: 1 << 4)
    public static let delete = Self(rawValue: 1 << 5)
    public static let every = Self(rawValue: .max)

    init(native: UInt32) {
        self = []
        if native & UInt32(DROPEFFECT_COPY) != 0 { insert(.copy) }
        if native & UInt32(DROPEFFECT_LINK) != 0 { insert(.link) }
        if native & UInt32(DROPEFFECT_MOVE) != 0 { insert(.move) }
    }

    var native: UInt32 {
        var value: UInt32 = 0
        if contains(.copy) { value |= UInt32(DROPEFFECT_COPY) }
        if contains(.link) { value |= UInt32(DROPEFFECT_LINK) }
        if contains(.move) { value |= UInt32(DROPEFFECT_MOVE) }
        return value
    }
}

public struct NSDraggingItemEnumerationOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let concurrent = Self(rawValue: 1 << 0)
    public static let clearNonenumeratedImages = Self(rawValue: 1 << 16)
}

public enum NSDraggingFormation { case `default`, none, pile, list, stack }
public enum NSSpringLoadingHighlight { case none, standard, emphasized }

public final class NSDraggingImageComponent {
    public let key: NSDraggingItem.ImageComponentKey
    public var contents: Any?
    public var frame = NSRect.zero
    public init(key: NSDraggingItem.ImageComponentKey) { self.key = key }
}

public class NSDraggingItem {
    public struct ImageComponentKey: Hashable {
        public let rawValue: String
        public init(_ value: String) { rawValue = value }
    }

    public let item: Any
    public var draggingFrame = NSRect.zero
    public var imageComponentsProvider: (() -> [NSDraggingImageComponent])?
    public var imageComponents: [NSDraggingImageComponent] { imageComponentsProvider?() ?? [] }

    public init(pasteboardWriter: any NSPasteboardWriting) { item = pasteboardWriter }
    init(readItem: Any) { item = readItem }
}

@MainActor
public protocol NSDraggingInfo: AnyObject {
    var draggingPasteboard: NSPasteboard { get }
    var draggingLocation: NSPoint { get }
    var draggingDestinationWindow: NSWindow? { get }
    var draggingSourceOperationMask: NSDragOperation { get }
    var draggingSequenceNumber: Int { get }
    var draggingSource: Any? { get }
    var draggedImageLocation: NSPoint { get }
    var draggedImage: NSImage? { get }
    var draggingFormation: NSDraggingFormation { get set }
    var animatesToDestination: Bool { get set }
    var numberOfValidItemsForDrop: Int { get set }
    var springLoadingHighlight: NSSpringLoadingHighlight { get }
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void)
}

@MainActor
private final class WindowsDraggingInfo: NSDraggingInfo {
    private static var nextSequence = 0

    let draggingPasteboard: NSPasteboard
    weak var draggingDestinationWindow: NSWindow?
    let draggingSequenceNumber: Int
    var draggingLocation: NSPoint
    var draggingSourceOperationMask: NSDragOperation
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop: Int
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    // OLE reports the pointer, but the source owns the optional drag image.
    var draggingSource: Any? { nil }
    var draggedImage: NSImage? { nil }
    var draggedImageLocation: NSPoint { draggingLocation }
    private var items: [Int: NSDraggingItem] = [:]

    init(board: NSPasteboard, window: NSWindow, point: NSPoint, operations: NSDragOperation) {
        Self.nextSequence &+= 1
        draggingSequenceNumber = Self.nextSequence
        draggingPasteboard = board
        draggingDestinationWindow = window
        draggingLocation = point
        draggingSourceOperationMask = operations
        numberOfValidItemsForDrop = board.pasteboardItems?.count ?? 0
    }

    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        guard let provided = draggingPasteboard.pasteboardItems else { return }
        var stop = ObjCBool(false)
        for (index, providedItem) in provided.enumerated() {
            guard let value = NSPasteboard.readObject(from: providedItem, forClasses: classes, options: searchOptions) else {
                if options.contains(.clearNonenumeratedImages) { items[index]?.imageComponentsProvider = nil }
                continue
            }
            let item = items[index].flatMap { type(of: $0.item) == type(of: value) ? $0 : nil }
                ?? NSDraggingItem(readItem: value)
            items[index] = item
            block(item, index, &stop)
            if stop.boolValue { break }
        }
    }
}

@MainActor
final class WindowsDropDestination {
    private weak var window: NSWindow?
    private weak var target: NSView?
    private var info: WindowsDraggingInfo?
    private var types: Set<NSPasteboard.PasteboardType> = []

    init(window: NSWindow) { self.window = window }

    func install(on handle: UnsafeMutableRawPointer) {
        craRegisterDropDestination(handle, Unmanaged.passUnretained(self).toOpaque()) { context, phase, data, x, y, effects in
            guard let context else { return 0 }
            return MainActor.assumeIsolated {
                Unmanaged<WindowsDropDestination>.fromOpaque(context).takeUnretainedValue()
                    .receive(phase, data: data, x: x, y: y, effects: effects)
            }
        }
    }

    private func receive(_ phase: CraDropPhase, data: UnsafeMutableRawPointer?, x: Int32, y: Int32, effects: UInt32) -> UInt32 {
        guard phase != CraDropLeave, let window, window.isVisible else {
            end()
            return 0
        }
        let scale = window.backingScaleFactor
        let point = NSPoint(x: CGFloat(x) / scale, y: window.frame.height - CGFloat(y) / scale)
        let operations = NSDragOperation(native: effects)
        if phase == CraDropEnter {
            end()
            guard let data else { return 0 }
            let board = NSPasteboard(dragData: data)
            types = Set(board.types ?? [])
            if !types.isEmpty {
                info = WindowsDraggingInfo(board: board, window: window, point: point, operations: operations)
            }
        }
        guard let info else { return 0 }
        info.draggingLocation = point
        info.draggingSourceOperationMask = operations
        window.contentView?.layoutSubtreeIfNeeded()

        var candidate = window.contentView?.hitTest(point)
        while let view = candidate, types.isDisjoint(with: view.registeredDraggedTypes) {
            candidate = view.superview
        }
        let entered = target !== candidate
        if entered {
            leaveTarget()
            target = candidate
        }

        var operation: NSDragOperation = []
        if let candidate {
            operation = entered ? candidate.draggingEntered(info) : candidate.draggingUpdated(info)
            operation.formIntersection(operations)
            if phase == CraDropPerform {
                // Clear our reference first: a Swift drop handler can close
                // its window and synchronously revoke this native destination.
                target = nil
                let windowStillOwnsTarget = candidate.window === window && !candidate.isHiddenOrHasHiddenAncestor
                if !operation.isEmpty, windowStillOwnsTarget, candidate.prepareForDragOperation(info),
                   candidate.window === window, candidate.performDragOperation(info) {
                    candidate.concludeDragOperation(info)
                } else {
                    operation = []
                    candidate.draggingExited(info)
                }
                candidate.draggingEnded(info)
            }
        }
        if phase == CraDropPerform { end() }
        return operation.native
    }

    private func leaveTarget() {
        let previous = target
        target = nil
        previous?.draggingExited(info)
    }

    private func end() {
        leaveTarget()
        info = nil
        types.removeAll()
    }
}
#endif
