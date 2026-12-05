import Foundation

/// A rounded AppKit path backed by the same CoreGraphics geometry as the canvas.
public final class NSBezierPath {
    private let path: CGPath

    public init(roundedRect rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) {
        path = CGPath(roundedRect: rect, cornerWidth: xRadius, cornerHeight: yRadius, transform: nil)
    }

    public func addClip() { NSGraphicsContext.current?.cgContext.clip(to: path) }
}
