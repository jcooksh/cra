import Foundation
import CoreGraphics

/// Device-independent sRGB color passed to the native painter.
public struct NSColor: Equatable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = Self.unit(red)
        self.green = Self.unit(green)
        self.blue = Self.unit(blue)
        self.alpha = Self.unit(alpha)
    }

    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: srgbRed, green: green, blue: blue, alpha: alpha)
    }

    public init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    public init(cgColor: CGColor) { self.init(red: cgColor.red, green: cgColor.green, blue: cgColor.blue, alpha: cgColor.alpha) }
    public var cgColor: CGColor { CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public var alphaComponent: CGFloat { alpha }
    public static let clear = NSColor(white: 0, alpha: 0)
    public static let black = NSColor(white: 0, alpha: 1)
    public static let white = NSColor(white: 1, alpha: 1)

    public func withAlphaComponent(_ alpha: CGFloat) -> NSColor {
        NSColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func unit(_ component: CGFloat) -> CGFloat {
        component.isFinite ? min(1, max(0, component)) : 0
    }
}

public final class CALayer {
    public enum CornerCurve { case circular, continuous }
    public var backgroundColor: CGColor? { didSet { changed?() } }
    public var borderColor: CGColor? { didSet { changed?() } }
    public var borderWidth: CGFloat = 0 { didSet { changed?() } }
    public var cornerRadius: CGFloat = 0 { didSet { changed?() } }
    public var cornerCurve: CornerCurve = .circular { didSet { changed?() } }
    public var masksToBounds = false { didSet { changed?() } }
    var changed: (() -> Void)?

    public init() {}
}

public struct NSViewLayerSnapshot {
    public let rect: NSRect
    public let clip: NSRect
    public let fill: NSColor?
    public let border: NSColor?
    public let borderWidth: CGFloat
    public let cornerRadius: CGFloat
    public let opacity: CGFloat
}

public final class NSAnimationContext {
    private static let threadKey = "Cra.AppKit.animation"
    public var duration: TimeInterval = 0.25

    fileprivate static var active: NSAnimationContext? {
        Thread.current.threadDictionary[threadKey] as? NSAnimationContext
    }

    public static func runAnimationGroup(_ changes: (NSAnimationContext) -> Void) {
        let previous = active
        let context = NSAnimationContext()
        Thread.current.threadDictionary[threadKey] = context
        defer {
            if let previous { Thread.current.threadDictionary[threadKey] = previous }
            else { Thread.current.threadDictionary.removeObject(forKey: threadKey) }
        }
        changes(context)
    }
}

public final class NSViewAnimator {
    private weak var view: NSView?
    init(_ view: NSView) { self.view = view }

    public var alphaValue: CGFloat {
        get { view?.alphaValue ?? 0 }
        set { view?.setAlpha(newValue, duration: NSAnimationContext.active?.duration ?? 0) }
    }
}
