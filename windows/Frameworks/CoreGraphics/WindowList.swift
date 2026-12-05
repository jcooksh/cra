#if os(Windows)
import Foundation

public typealias CGWindowID = UInt
public let kCGNullWindowID: CGWindowID = 0
public let kCGWindowNumber = "kCGWindowNumber"
public let kCGWindowOwnerPID = "kCGWindowOwnerPID"
public let kCGWindowBounds = "kCGWindowBounds"
public let kCGWindowLayer = "kCGWindowLayer"
public let kCGWindowAlpha = "kCGWindowAlpha"
public let kCGWindowSharingState = "kCGWindowSharingState"

public struct CGWindowListOption: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let optionAll: Self = []
    public static let optionOnScreenOnly = Self(rawValue: 1)
    public static let optionOnScreenAboveWindow = Self(rawValue: 2)
    public static let optionOnScreenBelowWindow = Self(rawValue: 4)
    public static let optionIncludingWindow = Self(rawValue: 8)
    public static let excludeDesktopElements = Self(rawValue: 16)
}

public extension CGRect {
    var dictionaryRepresentation: [String: Double] {
        ["X": Double(origin.x), "Y": Double(origin.y), "Width": Double(size.width), "Height": Double(size.height)]
    }
}
#endif
