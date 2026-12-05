#if os(Windows)
import Foundation

public final class NSAppearance: Equatable, Sendable {
    public enum Name: Sendable {
        case aqua, darkAqua
    }

    public let name: Name

    public init?(named name: Name) {
        self.name = name
    }

    public func bestMatch(from names: [Name]) -> Name? {
        names.contains(name) ? name : names.first
    }

    public static func == (lhs: NSAppearance, rhs: NSAppearance) -> Bool { lhs.name == rhs.name }

    static let light = NSAppearance(named: .aqua)!
    static let dark = NSAppearance(named: .darkAqua)!
}
#endif
