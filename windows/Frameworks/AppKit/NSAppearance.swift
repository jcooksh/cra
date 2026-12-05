#if os(Windows)
import Foundation

public final class NSAppearance: Equatable, Sendable {
    public enum Name: String, Sendable {
        case aqua = "NSAppearanceNameAqua"
        case darkAqua = "NSAppearanceNameDarkAqua"
    }

    private static let drawingKey = "Cra.AppKit.DrawingAppearance"
    private final class DrawingDefault: @unchecked Sendable {
        let lock = NSLock()
        var value = NSAppearance.light
    }
    private static let drawingDefault = DrawingDefault()

    static func setDrawingDefault(_ appearance: NSAppearance) {
        drawingDefault.lock.withLock { drawingDefault.value = appearance }
    }

    public static func currentDrawing() -> NSAppearance {
        if let current = Thread.current.threadDictionary[drawingKey] as? NSAppearance { return current }
        return drawingDefault.lock.withLock { drawingDefault.value }
    }

    public func performAsCurrentDrawingAppearance(_ changes: () -> Void) {
        let thread = Thread.current.threadDictionary
        let previous = thread[Self.drawingKey]
        thread[Self.drawingKey] = self
        defer {
            if let previous { thread[Self.drawingKey] = previous }
            else { thread.removeObject(forKey: Self.drawingKey) }
        }
        changes()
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
