@_exported import CoreGraphics
import Foundation

/// The graphics context scoped to the current view's draw call on the UI thread.
public final class NSGraphicsContext {
    private static let currentKey = "Cra.AppKit.graphicsContext"

    public static var current: NSGraphicsContext? {
        Thread.current.threadDictionary[currentKey] as? NSGraphicsContext
    }

    public let cgContext: CGContext

    private init(_ context: CGContext) { cgContext = context }

    private static func withCurrent(_ context: CGContext, _ draw: () -> Void) {
        let storage = Thread.current.threadDictionary
        let previous = storage[currentKey]
        storage[currentKey] = NSGraphicsContext(context)
        defer {
            if let previous { storage[currentKey] = previous }
            else { storage.removeObject(forKey: currentKey) }
        }
        draw()
    }

    #if os(Windows)
    static func paint(_ view: NSView, in dc: UnsafeMutableRawPointer, clip: NSRect, opacity: CGFloat,
                      windowHeight: CGFloat, scale: CGFloat) {
        func windowPixels(_ point: NSPoint) -> NSPoint {
            NSPoint(x: point.x * scale, y: (windowHeight - point.y) * scale)
        }
        func viewPixels(_ point: NSPoint) -> NSPoint { windowPixels(view.convert(point, to: nil)) }

        let origin = viewPixels(.zero)
        let x = viewPixels(NSPoint(x: 1, y: 0))
        let y = viewPixels(NSPoint(x: 0, y: 1))
        let transform = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                          c: y.x - origin.x, d: y.y - origin.y,
                                          tx: origin.x, ty: origin.y)
        let top = windowPixels(NSPoint(x: clip.minX, y: clip.maxY))
        let deviceClip = CGRect(origin: top, size: CGSize(width: clip.width * scale, height: clip.height * scale))
        let dirty = view.convert(clip, from: nil)
        WindowsCoreGraphics.draw(in: dc, clip: deviceClip, transform: transform) { ctx in
            MainActor.assumeIsolated {
                withCurrent(ctx) {
                    if opacity < 1 {
                        ctx.setAlpha(opacity)
                        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                        view.draw(dirty)
                        ctx.endTransparencyLayer()
                    } else {
                        view.draw(dirty)
                    }
                }
            }
        }
    }
    #endif
}
