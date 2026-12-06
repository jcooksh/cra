@_exported import CoreFoundation
@_exported import Foundation
@_exported import Observation
#if os(macOS)
@_exported import CoreGraphics
#elseif os(Windows)
import CoreGraphics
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
    public enum EventType: UInt64 {
        case leftMouseDown = 1, leftMouseUp = 2, rightMouseDown = 3, rightMouseUp = 4
        case mouseMoved = 5, leftMouseDragged = 6, rightMouseDragged = 7
        case mouseEntered = 8, mouseExited = 9, keyDown = 10, keyUp = 11, flagsChanged = 12
        case cursorUpdate = 17, scrollWheel = 22
        case otherMouseDown = 25, otherMouseUp = 26, otherMouseDragged = 27
        case magnify = 30, swipe = 31

        var inferredButton: Int {
            switch self {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged: 1
            case .otherMouseDown, .otherMouseUp, .otherMouseDragged: 2
            default: 0
            }
        }
    }

    public struct EventTypeMask: OptionSet {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }

        fileprivate init(_ type: EventType) { rawValue = 1 << type.rawValue }
        public static let leftMouseDown = Self(.leftMouseDown)
        public static let leftMouseUp = Self(.leftMouseUp)
        public static let rightMouseDown = Self(.rightMouseDown)
        public static let rightMouseUp = Self(.rightMouseUp)
        public static let rightMouseDragged = Self(.rightMouseDragged)
        public static let otherMouseDown = Self(.otherMouseDown)
        public static let otherMouseUp = Self(.otherMouseUp)
        public static let otherMouseDragged = Self(.otherMouseDragged)
        public static let mouseMoved = Self(.mouseMoved)
        public static let leftMouseDragged = Self(.leftMouseDragged)
        public static let mouseEntered = Self(.mouseEntered)
        public static let mouseExited = Self(.mouseExited)
        public static let keyDown = Self(.keyDown)
        public static let keyUp = Self(.keyUp)
        public static let flagsChanged = Self(.flagsChanged)
        public static let cursorUpdate = Self(.cursorUpdate)
        public static let scrollWheel = Self(.scrollWheel)
        public static let magnify = Self(.magnify)
        public static let swipe = Self(.swipe)
    }

    private final class LocalMonitor {
        let mask: EventTypeMask
        let handle: (NSEvent) -> NSEvent?

        init(mask: EventTypeMask, handle: @escaping (NSEvent) -> NSEvent?) {
            self.mask = mask
            self.handle = handle
        }
    }

    private final class LocalMonitors {
        let lock = NSLock()
        var entries: [LocalMonitor] = []
    }

    private static let localMonitors = LocalMonitors()

    /// Filters events delivered to Cra's own window host before its normal dispatch.
    public static func addLocalMonitorForEvents(matching mask: EventTypeMask,
                                                handler: @escaping (NSEvent) -> NSEvent?) -> Any? {
        let entry = LocalMonitor(mask: mask, handle: handler)
        localMonitors.lock.withLock { localMonitors.entries.append(entry) }
        return entry
    }

    public static func addGlobalMonitorForEvents(matching mask: EventTypeMask,
                                                 handler: @escaping (NSEvent) -> Void) -> Any? {
        NSObject()
    }

    public static var isSwipeTrackingFromScrollEventsEnabled: Bool { true }

    public static func removeMonitor(_ monitor: Any) {
        guard let entry = monitor as? LocalMonitor else { return }
        localMonitors.lock.withLock { localMonitors.entries.removeAll { $0 === entry } }
    }

    @MainActor static func filterLocal(_ event: NSEvent) -> NSEvent? {
        let entries = localMonitors.lock.withLock { localMonitors.entries }
        var event = event
        for entry in entries where entry.mask.contains(EventTypeMask(event.type)) {
            // A callback may remove another monitor, including one in this dispatch.
            let active = localMonitors.lock.withLock { localMonitors.entries.contains { $0 === entry } }
            guard active else { continue }
            let incoming = event
            guard let next = NSApplication.shared.withCurrentEvent(incoming, perform: { entry.handle(incoming) }) else { return nil }
            event = next
        }
        return event
    }

    public struct ModifierFlags: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = Self(rawValue: 1 << 16)
        public static let shift = Self(rawValue: 1 << 17)
        public static let control = Self(rawValue: 1 << 18)
        public static let option = Self(rawValue: 1 << 19)
        public static let command = Self(rawValue: 1 << 20)
        public static let numericPad = Self(rawValue: 1 << 21)
        public static let function = Self(rawValue: 1 << 23)
        public static let deviceIndependentFlagsMask = Self(rawValue: 0xffff_0000)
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
    private let addressedWindowNumber: Int
    public var windowNumber: Int { addressedWindowNumber != 0 ? addressedWindowNumber : window?.windowNumber ?? 0 }
    public let locationInWindow: NSPoint
    public let deltaX: CGFloat
    public let deltaY: CGFloat
    public let clickCount: Int
    public let buttonNumber: Int
    public let modifierFlags: ModifierFlags
    public let keyCode: UInt16
    public let characters: String?
    public let charactersIgnoringModifiers: String?
    let nativeMenuKey: String?
    public let isARepeat: Bool
    public let trackingNumber: Int
    public let userData: UnsafeMutableRawPointer?
    public let trackingArea: NSTrackingArea?
    public let eventNumber: Int
    public let pressure: Float
    public let timestamp: TimeInterval
    public let hasPreciseScrollingDeltas: Bool
    public let isDirectionInvertedFromDevice: Bool
    public let magnification: CGFloat
    public let phase: Phase
    public let momentumPhase: Phase
    public var scrollingDeltaX: CGFloat { deltaX }
    public var scrollingDeltaY: CGFloat { deltaY }
    #if os(Windows)
    private var backingCGEvent: CGEvent?
    #endif

    init(type: EventType, window: NSWindow?, at point: NSPoint, delta: NSPoint = .zero,
         clickCount: Int = 1, modifiers: ModifierFlags = [], precise: Bool = false,
         directionInverted: Bool = false, magnification: CGFloat = 0,
         phase: Phase = [], momentumPhase: Phase = [], keyCode: UInt16 = 0,
         characters: String? = nil, charactersIgnoringModifiers: String? = nil, nativeMenuKey: String? = nil, isARepeat: Bool = false,
         timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime, eventNumber: Int = 0, pressure: Float = 0, buttonNumber: Int? = nil,
         trackingNumber: Int = 0, userData: UnsafeMutableRawPointer? = nil, trackingArea: NSTrackingArea? = nil) {
        self.type = type
        self.window = window
        addressedWindowNumber = window?.windowNumber ?? 0
        locationInWindow = point
        deltaX = delta.x
        deltaY = delta.y
        self.clickCount = clickCount
        self.buttonNumber = buttonNumber ?? type.inferredButton
        modifierFlags = modifiers
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.nativeMenuKey = nativeMenuKey
        self.isARepeat = isARepeat
        self.timestamp = timestamp
        self.trackingNumber = trackingNumber
        self.userData = userData
        self.trackingArea = trackingArea
        self.eventNumber = eventNumber
        self.pressure = pressure
        hasPreciseScrollingDeltas = precise
        isDirectionInvertedFromDevice = directionInverted
        self.magnification = magnification
        self.phase = phase
        self.momentumPhase = momentumPhase
    }

    @MainActor public static func keyEvent(with type: EventType, location: NSPoint, modifierFlags: ModifierFlags,
                                          timestamp: TimeInterval, windowNumber: Int, context: NSGraphicsContext?,
                                          characters: String, charactersIgnoringModifiers: String, isARepeat: Bool,
                                          keyCode: UInt16) -> NSEvent? {
        guard type == .keyDown || type == .keyUp || type == .flagsChanged else { return nil }
        let window = NSApplication.shared.window(withWindowNumber: windowNumber)
        guard windowNumber == 0 || window != nil else { return nil }
        return NSEvent(type: type, window: window, at: location, clickCount: 0, modifiers: modifierFlags,
                       keyCode: keyCode, characters: characters, charactersIgnoringModifiers: charactersIgnoringModifiers,
                       isARepeat: isARepeat, timestamp: timestamp)
    }

    public convenience init(scrollAt point: NSPoint, deltaX: CGFloat, deltaY: CGFloat,
                            modifiers: ModifierFlags = [], window: NSWindow? = nil,
                            precise: Bool = false, phase: Phase = [], momentumPhase: Phase = []) {
        self.init(type: .scrollWheel, window: window, at: point, delta: NSPoint(x: deltaX, y: deltaY),
                  clickCount: 0, modifiers: modifiers, precise: precise, phase: phase, momentumPhase: momentumPhase)
    }

    #if os(Windows)
    public convenience init?(cgEvent: CGEvent) {
        let mappedType: EventType
        var mag: CGFloat = 0
        var phase = Phase()
        var momentum = Phase()
        var delta = NSPoint.zero
        var precise = false
        switch cgEvent.type {
        case .leftMouseDown: mappedType = .leftMouseDown
        case .leftMouseUp: mappedType = .leftMouseUp
        case .rightMouseDown: mappedType = .rightMouseDown
        case .rightMouseUp: mappedType = .rightMouseUp
        case .mouseMoved: mappedType = .mouseMoved
        case .leftMouseDragged: mappedType = .leftMouseDragged
        case .rightMouseDragged: mappedType = .rightMouseDragged
        case .otherMouseDown: mappedType = .otherMouseDown
        case .otherMouseUp: mappedType = .otherMouseUp
        case .otherMouseDragged: mappedType = .otherMouseDragged
        case .keyDown: mappedType = .keyDown
        case .keyUp: mappedType = .keyUp
        case .flagsChanged: mappedType = .flagsChanged
        case .scrollWheel:
            mappedType = .scrollWheel
            precise = cgEvent.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            let dx = precise ? cgEvent.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
                             : cgEvent.getDoubleValueField(.scrollWheelEventDeltaAxis2)
            let dy = precise ? cgEvent.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                             : cgEvent.getDoubleValueField(.scrollWheelEventDeltaAxis1)
            delta = NSPoint(x: CGFloat(dx), y: CGFloat(dy))
            phase = Self.phase(fromScrollPhase: cgEvent.getIntegerValueField(.scrollWheelEventScrollPhase))
            momentum = Self.phase(fromMomentumPhase: cgEvent.getIntegerValueField(.scrollWheelEventMomentumPhase))
        default:
            if cgEvent.type.rawValue == 29 {
                mappedType = .magnify
                if let phaseField = CGEventField(rawValue: 132) {
                    phase = Self.phase(fromScrollPhase: cgEvent.getIntegerValueField(phaseField))
                }
                if let magField = CGEventField(rawValue: 113) {
                    mag = CGFloat(cgEvent.getDoubleValueField(magField))
                }
            } else {
                return nil
            }
        }
        var flags: ModifierFlags = []
        if cgEvent.flags.contains(.maskAlphaShift) { flags.insert(.capsLock) }
        if cgEvent.flags.contains(.maskShift) { flags.insert(.shift) }
        if cgEvent.flags.contains(.maskControl) { flags.insert(.control) }
        if cgEvent.flags.contains(.maskAlternate) { flags.insert(.option) }
        if cgEvent.flags.contains(.maskCommand) { flags.insert(.command) }
        if cgEvent.flags.contains(.maskNumericPad) { flags.insert(.numericPad) }
        if cgEvent.flags.contains(.maskSecondaryFn) { flags.insert(.function) }
        let keyCode = UInt16(truncatingIfNeeded: cgEvent.getIntegerValueField(.keyboardEventKeycode))
        let clickCount = max(0, Int(cgEvent.getIntegerValueField(.mouseEventClickState)))
        let buttonNumber = Int(cgEvent.getIntegerValueField(.mouseEventButtonNumber))
        let pressure = Float(cgEvent.getDoubleValueField(.mouseEventPressure))
        let eventNumber = Int(cgEvent.getIntegerValueField(.mouseEventNumber))
        self.init(type: mappedType, window: nil, at: cgEvent.location, delta: delta,
                  clickCount: clickCount, modifiers: flags, precise: precise,
                  magnification: mag, phase: phase, momentumPhase: momentum,
                  keyCode: keyCode, eventNumber: eventNumber, pressure: pressure,
                  buttonNumber: buttonNumber)
        backingCGEvent = cgEvent
    }

    public var cgEvent: CGEvent? {
        if let backingCGEvent { return backingCGEvent }
        let event: CGEvent?
        switch type {
        case .scrollWheel:
            event = CGEvent(scrollWheelEvent2Source: nil, units: hasPreciseScrollingDeltas ? .pixel : .line,
                            wheelCount: 2, wheel1: Int32(deltaY.rounded()), wheel2: Int32(deltaX.rounded()), wheel3: 0)
        case .keyDown, .keyUp, .flagsChanged:
            event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: type == .keyDown)
            if type == .flagsChanged { event?.type = .flagsChanged }
        default:
            let mouseType = CGEventType(rawValue: UInt32(truncatingIfNeeded: type.rawValue)) ?? .null
            let button: CGMouseButton = buttonNumber == 1 ? .right : (buttonNumber == 2 ? .center : .left)
            event = CGEvent(mouseEventSource: nil, mouseType: mouseType, mouseCursorPosition: locationInWindow, mouseButton: button)
        }
        guard let event else { return nil }
        var flags: CGEventFlags = []
        if modifierFlags.contains(.capsLock) { flags.insert(.maskAlphaShift) }
        if modifierFlags.contains(.shift) { flags.insert(.maskShift) }
        if modifierFlags.contains(.control) { flags.insert(.maskControl) }
        if modifierFlags.contains(.option) { flags.insert(.maskAlternate) }
        if modifierFlags.contains(.command) { flags.insert(.maskCommand) }
        if modifierFlags.contains(.numericPad) { flags.insert(.maskNumericPad) }
        if modifierFlags.contains(.function) { flags.insert(.maskSecondaryFn) }
        event.flags = flags
        event.location = locationInWindow
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(buttonNumber))
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        event.setIntegerValueField(.mouseEventNumber, value: Int64(eventNumber))
        event.setDoubleValueField(.mouseEventPressure, value: Double(pressure))
        return event
    }

    private static func phase(fromScrollPhase raw: Int64) -> Phase {
        switch raw {
        case 1: return .began
        case 2: return .changed
        case 4: return .ended
        case 8: return .cancelled
        case 128: return .mayBegin
        default: return []
        }
    }

    private static func phase(fromMomentumPhase raw: Int64) -> Phase {
        switch raw {
        case 1: return .began
        case 2: return .changed
        case 3: return .ended
        default: return []
        }
    }
    #endif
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
        public static let activeInActiveApp = Self(rawValue: 1 << 7)
        public static let assumeInside = Self(rawValue: 1 << 8)
    }

    public let rect: NSRect
    public let options: Options
    public private(set) weak var owner: AnyObject?
    public let userInfo: [AnyHashable: Any]?

    public init(rect: NSRect, options: Options, owner: AnyObject?, userInfo: [AnyHashable: Any]? = nil) {
        self.rect = rect
        self.options = options
        self.owner = owner
        self.userInfo = userInfo
    }
}
