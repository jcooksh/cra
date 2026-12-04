@_exported import Foundation
#if os(macOS)
@_exported import CoreGraphics
#endif

public typealias NSPoint = CGPoint
public typealias NSRect = CGRect
public typealias NSSize = CGSize

public struct NSUserInterfaceItemIdentifier: RawRepresentable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.init(rawValue: rawValue) }
}

public enum NSWindowOrderingMode: Int {
    case below = -1
    case out = 0
    case above = 1
}

public enum NSBackingStoreType: UInt { case retained, nonretained, buffered }

public final class NSEvent {
    public enum EventType {
        case leftMouseDown, leftMouseDragged, leftMouseUp, mouseMoved, mouseEntered, mouseExited, cursorUpdate, scrollWheel
    }

    public struct ModifierFlags: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = Self(rawValue: 1 << 16)
        public static let shift = Self(rawValue: 1 << 17)
        public static let control = Self(rawValue: 1 << 18)
        public static let option = Self(rawValue: 1 << 19)
        public static let command = Self(rawValue: 1 << 20)
    }

    public struct Phase: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let began = Self(rawValue: 1 << 0)
        public static let stationary = Self(rawValue: 1 << 1)
        public static let changed = Self(rawValue: 1 << 2)
        public static let ended = Self(rawValue: 1 << 3)
        public static let cancelled = Self(rawValue: 1 << 4)
        public static let mayBegin = Self(rawValue: 1 << 5)
    }

    public let type: EventType
    public weak var window: NSWindow?
    public let locationInWindow: NSPoint
    public let deltaX: CGFloat
    public let deltaY: CGFloat
    public let clickCount: Int
    public let modifierFlags: ModifierFlags
    public let timestamp: TimeInterval
    public let hasPreciseScrollingDeltas: Bool
    public let phase: Phase
    public let momentumPhase: Phase
    public var scrollingDeltaX: CGFloat { deltaX }
    public var scrollingDeltaY: CGFloat { deltaY }

    init(type: EventType, window: NSWindow?, at point: NSPoint, delta: NSPoint = .zero,
         clickCount: Int = 1, modifiers: ModifierFlags = [], precise: Bool = false,
         phase: Phase = [], momentumPhase: Phase = []) {
        self.type = type
        self.window = window
        locationInWindow = point
        deltaX = delta.x
        deltaY = delta.y
        self.clickCount = clickCount
        modifierFlags = modifiers
        timestamp = ProcessInfo.processInfo.systemUptime
        hasPreciseScrollingDeltas = precise
        self.phase = phase
        self.momentumPhase = momentumPhase
    }

    public convenience init(scrollAt point: NSPoint, deltaX: CGFloat, deltaY: CGFloat,
                            modifiers: ModifierFlags = [], window: NSWindow? = nil,
                            precise: Bool = false, phase: Phase = [], momentumPhase: Phase = []) {
        self.init(type: .scrollWheel, window: window, at: point, delta: NSPoint(x: deltaX, y: deltaY),
                  clickCount: 0, modifiers: modifiers, precise: precise, phase: phase, momentumPhase: momentumPhase)
    }
}

public final class NSCursor: Equatable {
    public enum Kind { case arrow, resizeLeftRight, resizeUpDown, iBeam, pointingHand }

    public let kind: Kind
    private init(_ kind: Kind) { self.kind = kind }

    public static let arrow = NSCursor(.arrow)
    public static let resizeLeftRight = NSCursor(.resizeLeftRight)
    public static let resizeUpDown = NSCursor(.resizeUpDown)
    public static let iBeam = NSCursor(.iBeam)
    public static let pointingHand = NSCursor(.pointingHand)

    private static let threadKey = "Cra.AppKit.currentCursor"
    public static var current: NSCursor { Thread.current.threadDictionary[threadKey] as? NSCursor ?? .arrow }

    public func set() { Thread.current.threadDictionary[Self.threadKey] = self }

    public static func == (lhs: NSCursor, rhs: NSCursor) -> Bool { lhs.kind == rhs.kind }
}

public final class NSTrackingArea {
    public struct Options: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mouseEnteredAndExited = Self(rawValue: 1 << 0)
        public static let mouseMoved = Self(rawValue: 1 << 1)
        public static let cursorUpdate = Self(rawValue: 1 << 2)
        public static let activeInKeyWindow = Self(rawValue: 1 << 3)
        public static let activeAlways = Self(rawValue: 1 << 4)
        public static let inVisibleRect = Self(rawValue: 1 << 5)
        public static let enabledDuringMouseDrag = Self(rawValue: 1 << 6)
    }

    public let rect: NSRect
    public let options: Options
    public private(set) weak var owner: AnyObject?
    public let userInfo: [AnyHashable: Any]?

    public init(rect: NSRect, options: Options, owner: AnyObject?, userInfo: [AnyHashable: Any]?) {
        self.rect = rect
        self.options = options
        self.owner = owner
        self.userInfo = userInfo
    }
}
