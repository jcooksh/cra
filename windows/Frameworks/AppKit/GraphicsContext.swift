@_exported import CoreGraphics
import Foundation

public typealias NSImageInterpolation = CGInterpolationQuality

/// The graphics context scoped to the current thread's drawing operation.
public final class NSGraphicsContext {
    private static let currentKey = "Cra.AppKit.graphicsContext"
    private static let savedKey = "Cra.AppKit.savedGraphicsContexts"

    private final class SavedContexts { var contexts: [NSGraphicsContext?] = [] }

    public static var current: NSGraphicsContext? {
        get { Thread.current.threadDictionary[currentKey] as? NSGraphicsContext }
        set {
            let storage = Thread.current.threadDictionary
            if let newValue { storage[currentKey] = newValue }
            else { storage.removeObject(forKey: currentKey) }
        }
    }

    public static func saveGraphicsState() {
        let storage = Thread.current.threadDictionary
        let saved = storage[savedKey] as? SavedContexts ?? SavedContexts()
        let context = current
        context?.cgContext.saveGState()
        saved.contexts.append(context)
        storage[savedKey] = saved
    }

    public static func restoreGraphicsState() {
        let storage = Thread.current.threadDictionary
        guard let saved = storage[savedKey] as? SavedContexts, !saved.contexts.isEmpty else { return }
        let context = saved.contexts.removeLast()
        if saved.contexts.isEmpty { storage.removeObject(forKey: savedKey) }
        current = context
        context?.cgContext.restoreGState()
    }

    public let cgContext: CGContext

    public var imageInterpolation: NSImageInterpolation {
        get { cgContext.interpolationQuality }
        set { cgContext.interpolationQuality = newValue }
    }

    private init(_ context: CGContext) { cgContext = context }

    private static func withCurrent(_ context: CGContext, _ draw: () -> Void) {
        let previous = current
        current = NSGraphicsContext(context)
        defer { current = previous }
        draw()
    }

    #if os(Windows)
    public convenience init?(bitmapImageRep: NSBitmapImageRep) { self.init(bitmapImageRep.context) }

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
