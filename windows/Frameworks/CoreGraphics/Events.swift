#if os(Windows)
import Foundation
import WinSDK

public typealias CGKeyCode = UInt16
public typealias CGEventTimestamp = UInt64
public typealias CGEventMask = UInt64

public enum CGError: Int32, Equatable, Sendable {
    case success = 0
    case failure = 1000
    case illegalArgument = 1001
    case invalidConnection = 1002
    case invalidContext = 1003
    case cannotComplete = 1004
    case notImplemented = 1006
    case rangeCheck = 1007
    case typeCheck = 1008
    case invalidOperation = 1010
    case noneAvailable = 1011
}

public enum CGMouseButton: UInt32, Equatable, Sendable {
    case left = 0
    case right = 1
    case center = 2
}

public enum CGScrollEventUnit: UInt32, Equatable, Sendable {
    case pixel = 0
    case line = 1
}

public enum CGScrollPhase: UInt32, Equatable, Sendable {
    case began = 1
    case changed = 2
    case ended = 4
    case cancelled = 8
    case mayBegin = 128
}

public enum CGMomentumScrollPhase: UInt32, Equatable, Sendable {
    case none = 0
    case begin = 1
    case `continue` = 2
    case end = 3
}

public enum CGGesturePhase: UInt32, Equatable, Sendable {
    case none = 0
    case began = 1
    case changed = 2
    case ended = 4
    case cancelled = 8
    case mayBegin = 128
}

public enum CGEventTapLocation: UInt32, Equatable, Sendable {
    case cghidEventTap = 0
    case cgSessionEventTap = 1
    case cgAnnotatedSessionEventTap = 2
}

public enum CGEventTapPlacement: UInt32, Equatable, Sendable {
    case headInsertEventTap = 0
    case tailAppendEventTap = 1
}

public enum CGEventTapOptions: UInt32, Equatable, Sendable {
    case defaultTap = 0
    case listenOnly = 1
}

public enum CGEventMouseSubtype: UInt32, Equatable, Sendable {
    case defaultType = 0
    case tabletPoint = 1
    case tabletProximity = 2
}

public struct CGEventFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let maskAlphaShift = CGEventFlags(rawValue: 0x0001_0000)
    public static let maskShift = CGEventFlags(rawValue: 0x0002_0000)
    public static let maskControl = CGEventFlags(rawValue: 0x0004_0000)
    public static let maskAlternate = CGEventFlags(rawValue: 0x0008_0000)
    public static let maskCommand = CGEventFlags(rawValue: 0x0010_0000)
    public static let maskNumericPad = CGEventFlags(rawValue: 0x0020_0000)
    public static let maskHelp = CGEventFlags(rawValue: 0x0040_0000)
    public static let maskSecondaryFn = CGEventFlags(rawValue: 0x0080_0000)
    public static let maskNonCoalesced = CGEventFlags(rawValue: 0x0000_0100)
}

/// Open C-enum-compatible representation of Quartz `CGEventType`.
/// Accepts any `UInt32` rawValue (including private gesture type 29 and `~0`) via failable `init?(rawValue:)`.
public struct CGEventType: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt32

    public init?(rawValue: UInt32) { self.rawValue = rawValue }
    private init(_ raw: UInt32) { self.rawValue = raw }

    public static let null = CGEventType(0)
    public static let leftMouseDown = CGEventType(1)
    public static let leftMouseUp = CGEventType(2)
    public static let rightMouseDown = CGEventType(3)
    public static let rightMouseUp = CGEventType(4)
    public static let mouseMoved = CGEventType(5)
    public static let leftMouseDragged = CGEventType(6)
    public static let rightMouseDragged = CGEventType(7)
    public static let keyDown = CGEventType(10)
    public static let keyUp = CGEventType(11)
    public static let flagsChanged = CGEventType(12)
    public static let scrollWheel = CGEventType(22)
    public static let tabletPointer = CGEventType(23)
    public static let tabletProximity = CGEventType(24)
    public static let otherMouseDown = CGEventType(25)
    public static let otherMouseUp = CGEventType(26)
    public static let otherMouseDragged = CGEventType(27)
    public static let tapDisabledByTimeout = CGEventType(0xFFFF_FFFE)
    public static let tapDisabledByUserInput = CGEventType(0xFFFF_FFFF)
    public static let any = CGEventType(0xFFFF_FFFF)
}

/// Open C-enum-compatible representation of Quartz `CGEventField`.
/// Accepts any `UInt32` rawValue (including gesture/window fields) via failable `init?(rawValue:)`.
public struct CGEventField: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt32

    public init?(rawValue: UInt32) { self.rawValue = rawValue }
    private init(_ raw: UInt32) { self.rawValue = raw }

    public static let mouseEventNumber = CGEventField(0)
    public static let mouseEventClickState = CGEventField(1)
    public static let mouseEventPressure = CGEventField(2)
    public static let mouseEventButtonNumber = CGEventField(3)
    public static let mouseEventDeltaX = CGEventField(4)
    public static let mouseEventDeltaY = CGEventField(5)
    public static let mouseEventInstantMouser = CGEventField(6)
    public static let mouseEventSubtype = CGEventField(7)
    public static let keyboardEventAutorepeat = CGEventField(8)
    public static let keyboardEventKeycode = CGEventField(9)
    public static let keyboardEventKeyboardType = CGEventField(10)
    public static let scrollWheelEventDeltaAxis1 = CGEventField(11)
    public static let scrollWheelEventDeltaAxis2 = CGEventField(12)
    public static let scrollWheelEventDeltaAxis3 = CGEventField(13)
    public static let scrollWheelEventInstantMouser = CGEventField(14)
    public static let tabletEventPointX = CGEventField(15)
    public static let tabletEventPointY = CGEventField(16)
    public static let tabletEventPointZ = CGEventField(17)
    public static let tabletEventPointButtons = CGEventField(18)
    public static let tabletEventPointPressure = CGEventField(19)
    public static let tabletEventTiltX = CGEventField(20)
    public static let tabletEventTiltY = CGEventField(21)
    public static let tabletEventRotation = CGEventField(22)
    public static let tabletEventTangentialPressure = CGEventField(23)
    public static let tabletEventDeviceID = CGEventField(24)
    public static let tabletEventVendor1 = CGEventField(25)
    public static let tabletEventVendor2 = CGEventField(26)
    public static let tabletEventVendor3 = CGEventField(27)
    public static let tabletProximityEventVendorID = CGEventField(28)
    public static let tabletProximityEventTabletID = CGEventField(29)
    public static let tabletProximityEventPointerID = CGEventField(30)
    public static let tabletProximityEventDeviceID = CGEventField(31)
    public static let tabletProximityEventSystemTabletID = CGEventField(32)
    public static let tabletProximityEventVendorPointerType = CGEventField(33)
    public static let tabletProximityEventVendorPointerSerialNumber = CGEventField(34)
    public static let tabletProximityEventVendorUniqueID = CGEventField(35)
    public static let tabletProximityEventCapabilityMask = CGEventField(36)
    public static let tabletProximityEventPointerType = CGEventField(37)
    public static let tabletProximityEventEnterProximity = CGEventField(38)
    public static let eventTargetProcessSerialNumber = CGEventField(39)
    public static let eventTargetUnixProcessID = CGEventField(40)
    public static let eventSourceUnixProcessID = CGEventField(41)
    public static let eventSourceUserData = CGEventField(42)
    public static let eventSourceUserID = CGEventField(43)
    public static let eventSourceGroupID = CGEventField(44)
    public static let eventSourceStateID = CGEventField(45)
    public static let scrollWheelEventIsContinuous = CGEventField(88)
    public static let mouseEventWindowUnderMousePointer = CGEventField(91)
    public static let mouseEventWindowUnderMousePointerThatCanHandleThisEvent = CGEventField(92)
    public static let scrollWheelEventFixedPtDeltaAxis1 = CGEventField(93)
    public static let scrollWheelEventFixedPtDeltaAxis2 = CGEventField(94)
    public static let scrollWheelEventFixedPtDeltaAxis3 = CGEventField(95)
    public static let scrollWheelEventPointDeltaAxis1 = CGEventField(96)
    public static let scrollWheelEventPointDeltaAxis2 = CGEventField(97)
    public static let scrollWheelEventPointDeltaAxis3 = CGEventField(98)
    public static let scrollWheelEventScrollPhase = CGEventField(99)
    public static let scrollWheelEventScrollCount = CGEventField(100)
    public static let scrollWheelEventMomentumPhase = CGEventField(123)
    public static let eventUnacceleratedPointerMovementX = CGEventField(170)
    public static let eventUnacceleratedPointerMovementY = CGEventField(171)
    public static let scrollWheelEventMomentumOptionPhase = CGEventField(173)
    public static let scrollWheelEventAcceleratedDeltaAxis2 = CGEventField(175)
    public static let scrollWheelEventAcceleratedDeltaAxis1 = CGEventField(176)
    public static let scrollWheelEventRawDeltaAxis2 = CGEventField(177)
    public static let scrollWheelEventRawDeltaAxis1 = CGEventField(178)
}

public final class CGEvent: @unchecked Sendable {
    private let lock = NSLock()
    private var _type: CGEventType
    private var _flags: CGEventFlags
    private var _location: CGPoint
    private var _timestamp: CGEventTimestamp
    private var integerFields: [UInt32: Int64]
    private var doubleFields: [UInt32: Double]

    public var type: CGEventType {
        get { lock.withLock { _type } }
        set { lock.withLock { _type = newValue } }
    }

    public var flags: CGEventFlags {
        get { lock.withLock { _flags } }
        set { lock.withLock { _flags = newValue } }
    }

    public var location: CGPoint {
        get { lock.withLock { _location } }
        set { lock.withLock { _location = newValue } }
    }

    public var timestamp: CGEventTimestamp {
        get { lock.withLock { _timestamp } }
        set { lock.withLock { _timestamp = newValue } }
    }

    private init(type: CGEventType, flags: CGEventFlags = [], location: CGPoint = .zero,
                 timestamp: CGEventTimestamp = UInt64(GetTickCount64()) &* 1_000_000,
                 integerFields: [UInt32: Int64] = [:], doubleFields: [UInt32: Double] = [:]) {
        self._type = type
        self._flags = flags
        self._location = location
        self._timestamp = timestamp
        self.integerFields = integerFields
        self.doubleFields = doubleFields
    }

    public convenience init?(source: CGEventSource?) {
        var ints: [UInt32: Int64] = [:]
        if let source { ints[CGEventField.eventSourceStateID.rawValue] = Int64(source.stateID.rawValue) }
        self.init(type: .null, integerFields: ints)
    }

    public convenience init?(mouseEventSource source: CGEventSource?, mouseType: CGEventType,
                             mouseCursorPosition: CGPoint, mouseButton: CGMouseButton) {
        var ints: [UInt32: Int64] = [CGEventField.mouseEventButtonNumber.rawValue: Int64(mouseButton.rawValue)]
        if let source { ints[CGEventField.eventSourceStateID.rawValue] = Int64(source.stateID.rawValue) }
        self.init(type: mouseType, location: mouseCursorPosition, integerFields: ints)
    }

    public convenience init?(keyboardEventSource source: CGEventSource?, virtualKey: CGKeyCode, keyDown: Bool) {
        var ints: [UInt32: Int64] = [CGEventField.keyboardEventKeycode.rawValue: Int64(virtualKey)]
        if let source { ints[CGEventField.eventSourceStateID.rawValue] = Int64(source.stateID.rawValue) }
        self.init(type: keyDown ? .keyDown : .keyUp, integerFields: ints)
    }

    public convenience init?(scrollWheelEvent2Source source: CGEventSource?, units: CGScrollEventUnit,
                             wheelCount: UInt32, wheel1: Int32, wheel2: Int32, wheel3: Int32) {
        let continuous: Int64 = units == .pixel ? 1 : 0
        var ints: [UInt32: Int64] = [
            CGEventField.scrollWheelEventIsContinuous.rawValue: continuous,
            CGEventField.scrollWheelEventDeltaAxis1.rawValue: Int64(wheel1),
            CGEventField.scrollWheelEventDeltaAxis2.rawValue: wheelCount >= 2 ? Int64(wheel2) : 0,
            CGEventField.scrollWheelEventDeltaAxis3.rawValue: wheelCount >= 3 ? Int64(wheel3) : 0,
        ]
        var doubles: [UInt32: Double] = [
            CGEventField.scrollWheelEventDeltaAxis1.rawValue: Double(wheel1),
            CGEventField.scrollWheelEventDeltaAxis2.rawValue: wheelCount >= 2 ? Double(wheel2) : 0,
            CGEventField.scrollWheelEventDeltaAxis3.rawValue: wheelCount >= 3 ? Double(wheel3) : 0,
        ]
        if units == .pixel {
            ints[CGEventField.scrollWheelEventPointDeltaAxis1.rawValue] = Int64(wheel1)
            ints[CGEventField.scrollWheelEventPointDeltaAxis2.rawValue] = wheelCount >= 2 ? Int64(wheel2) : 0
            ints[CGEventField.scrollWheelEventPointDeltaAxis3.rawValue] = wheelCount >= 3 ? Int64(wheel3) : 0
            doubles[CGEventField.scrollWheelEventPointDeltaAxis1.rawValue] = Double(wheel1)
            doubles[CGEventField.scrollWheelEventPointDeltaAxis2.rawValue] = wheelCount >= 2 ? Double(wheel2) : 0
            doubles[CGEventField.scrollWheelEventPointDeltaAxis3.rawValue] = wheelCount >= 3 ? Double(wheel3) : 0
        }
        if let source { ints[CGEventField.eventSourceStateID.rawValue] = Int64(source.stateID.rawValue) }
        self.init(type: .scrollWheel, integerFields: ints, doubleFields: doubles)
    }

    public func copy() -> CGEvent? {
        lock.withLock {
            CGEvent(type: _type, flags: _flags, location: _location, timestamp: _timestamp,
                    integerFields: integerFields, doubleFields: doubleFields)
        }
    }

    public func getIntegerValueField(_ field: CGEventField) -> Int64 {
        lock.withLock { integerFields[field.rawValue] ?? 0 }
    }

    public func setIntegerValueField(_ field: CGEventField, value: Int64) {
        lock.withLock {
            integerFields[field.rawValue] = value
            doubleFields[field.rawValue] = Double(value)
        }
    }

    public func getDoubleValueField(_ field: CGEventField) -> Double {
        lock.withLock {
            if let value = doubleFields[field.rawValue] { return value }
            if let integer = integerFields[field.rawValue] { return Double(integer) }
            return 0
        }
    }

    public func setDoubleValueField(_ field: CGEventField, value: Double) {
        lock.withLock {
            doubleFields[field.rawValue] = value
            if value.isFinite {
                let clamped = min(Double(Int64.max / 2), max(Double(Int64.min / 2), value.rounded()))
                integerFields[field.rawValue] = Int64(clamped)
            } else {
                integerFields[field.rawValue] = 0
            }
        }
    }

    public func post(tap: CGEventTapLocation) {
        let (eventType, pos) = lock.withLock { (_type, _location) }
        if eventType == .mouseMoved {
            _ = CGWarpMouseCursorPosition(pos)
        }
    }

    public func postToPid(_ pid: Int32) {}
}

@discardableResult
public func CGWarpMouseCursorPosition(_ newCursorPosition: CGPoint) -> CGError {
    guard newCursorPosition.x.isFinite, newCursorPosition.y.isFinite else { return .illegalArgument }
    let x = Int32(clamping: Int(newCursorPosition.x.rounded()))
    let y = Int32(clamping: Int(newCursorPosition.y.rounded()))
    return SetCursorPos(x, y) ? .success : .failure
}

@discardableResult
public func CGAssociateMouseAndMouseCursorPosition(_ connected: Int32) -> CGError {
    .success
}
#endif
