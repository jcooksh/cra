import AppKit
import Foundation

@MainActor
func checkBezierDrawing() -> [(Bool, String)] {
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 64 * 4, bitsPerPixel: 32),
          let graphics = NSGraphicsContext(bitmapImageRep: image) else { return [(false, "create graphics context")] }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics

    let ring = NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: 56, height: 56), xRadius: 5, yRadius: 5)
    ring.append(NSBezierPath(ovalIn: NSRect(x: 16, y: 16, width: 32, height: 32)))
    ring.windingRule = .evenOdd
    let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    red.setFill()
    ring.fill()
    NSGraphicsContext.saveGraphicsState()
    ring.addClip()
    blue.setFill()
    NSRect(x: 32, y: 0, width: 32, height: 64).fill()
    NSGraphicsContext.restoreGraphicsState()

    let arc = NSBezierPath()
    arc.appendArc(withCenter: NSPoint(x: 32, y: 32), radius: 8, startAngle: 52, endAngle: 308)
    arc.lineWidth = 4
    arc.lineCapStyle = .round
    red.setStroke()
    arc.stroke()

    guard let pixels = image.bitmapData else { return [(false, "read rendered path pixels")] }
    func channel(_ x: Int, _ y: Int, _ c: Int) -> UInt8 { pixels[(y * 64 + x) * 4 + c] }
    return [
        (channel(10, 32, 0) == 255 && channel(53, 32, 2) == 255 && channel(32, 32, 3) == 0,
         "compound even-odd fill and clip leave the hole intact and paint both sides"),
        (channel(24, 32, 0) > 240 && channel(40, 32, 3) == 0 &&
         abs(arc.bounds.minX - 24) < 0.02 && abs(arc.bounds.maxY - 40) < 0.02,
         "Cra menu icon arc has the original bounds, stroke width and right-hand opening"),
    ]
}
