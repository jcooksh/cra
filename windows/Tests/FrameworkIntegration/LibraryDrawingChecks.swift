#if CRA_COMPLETE_CORE
@testable import CraCore
#endif
import CoreGraphics
import Foundation
import FrameworkTestSupport

/// Paints the unchanged CraCore icon implementation and checks the native framebuffer.
func drawAndCheckLibraryRail(in dc: UnsafeMutableRawPointer, x: Int32, y: Int32, scale: CGFloat) -> Bool {
    let deviceSize = Int32((LibraryRailIcons.canvas * scale).rounded())
    let gap = Int32((6 * scale).rounded())
    guard deviceSize >= 16 else { return false }
    let primary = CGColor(red: 0.87, green: 0.12, blue: 0.09, alpha: 1)
    let secondary = CGColor(red: 0.09, green: 0.74, blue: 0.31, alpha: 1)
    for (index, icon) in LibraryRailIcon.allCases.enumerated() {
        let left = x + Int32(index) * (deviceSize + gap)
        let rect = CGRect(x: Int(left), y: Int(y), width: Int(deviceSize), height: Int(deviceSize))
        let factor = CGFloat(deviceSize) / LibraryRailIcons.canvas
        let transform = CGAffineTransform(scaleX: factor, y: factor)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        let painted = WindowsCoreGraphics.draw(in: dc, clip: rect, transform: transform) {
            LibraryRailIcons.draw(icon, frame: 1, in: $0, primary: primary, secondary: secondary)
        }
        guard painted else {
            print("Native Library drawing failed for \(icon.rawValue).")
            return false
        }

        var hasInk = false
        var hasFill = false
        for py in stride(from: y, to: y + deviceSize, by: 2) {
            for px in stride(from: left, to: left + deviceSize, by: 2) {
                let pixel = testReadPixel(dc, px, py)
                guard pixel != UInt32.max else { return false }
                let r = (pixel >> 16) & 255, g = (pixel >> 8) & 255, b = pixel & 255
                hasInk = hasInk || (r > 160 && g < 130 && b < 130)
                hasFill = hasFill || (g > 145 && r < 130 && b < 155)
                if hasInk && hasFill { break }
            }
            if hasInk && hasFill { break }
        }
        guard hasInk && hasFill else {
            print("Native Library pixels for \(icon.rawValue) had ink \(hasInk) and fill \(hasFill).")
            return false
        }
    }
    return checkDrawingCompositing(in: dc, x: x, y: y + deviceSize + gap)
}

private func checkDrawingCompositing(in dc: UnsafeMutableRawPointer, x: Int32, y: Int32) -> Bool {
    let rect = CGRect(x: Int(x), y: Int(y), width: 28, height: 18)
    let holeBefore = testReadPixel(dc, x + 11, y + 9)
    let clippedBefore = testReadPixel(dc, x + 24, y + 9)
    guard holeBefore != UInt32.max, clippedBefore != UInt32.max else { return false }
    let painted = WindowsCoreGraphics.draw(in: dc, clip: rect,
                                             transform: CGAffineTransform(translationX: rect.minX, y: rect.minY)) { ctx in
        ctx.clip(to: CGRect(x: 0, y: 0, width: 21, height: 18))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(CGColor(red: 0.84, green: 0.09, blue: 0.12, alpha: 1))
        ctx.addPath(CGPath(rect: CGRect(x: 0, y: 0, width: 28, height: 18), transform: nil))
        ctx.fillPath()
        ctx.setBlendMode(.clear)
        ctx.addPath(CGPath(rect: CGRect(x: 8, y: 3, width: 6, height: 12), transform: nil))
        ctx.fillPath()
        ctx.endTransparencyLayer()
    }
    guard painted else {
        print("Native drawing of the compositing sample failed.")
        return false
    }
    let ink = testReadPixel(dc, x + 3, y + 9)
    let holeAfter = testReadPixel(dc, x + 11, y + 9)
    let clippedAfter = testReadPixel(dc, x + 24, y + 9)
    let keptInk = ink != UInt32.max && (ink >> 16) & 255 > 160 && (ink >> 8) & 255 < 100
    let keptHole = holeAfter == holeBefore
    let keptClip = clippedAfter == clippedBefore
    if !keptInk || !keptHole || !keptClip {
        print("Native drawing compositing kept ink \(keptInk), layer cutout \(keptHole), and clip \(keptClip).")
    }
    return keptInk && keptHole && keptClip
}
