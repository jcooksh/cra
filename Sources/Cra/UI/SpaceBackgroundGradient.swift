import AppKit
import SwiftUI

@MainActor
enum SpaceBackgroundGradient {
    /// Colours sampled evenly along the gradient, blended in Oklab as Arc's are (#669); a gradient
    /// layer's straight blend between this many is within 1/255 of the curve.
    static let sampleCount = 9

    static func samples(_ palette: SpacePalette) -> [NSColor] {
        let stops = stops(palette).map { s -> SpaceGradient.RGBA in
            let c = s.color.usingColorSpace(.sRGB) ?? .gray
            return SpaceGradient.RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
        }
        return SpaceGradient.samples(stops, count: sampleCount).map {
            NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: $0.a)
        }
    }

    /// A gradient layer's start and end for a frame of `size` (unit points, y up as Core Animation has them).
    static func layerAxis(_ size: CGSize) -> (start: CGPoint, end: CGPoint) {
        guard size.width > 0, size.height > 0 else { return (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)) }
        let e = SpaceGradient.unitEnd(width: size.width, height: size.height)
        return (CGPoint(x: 0, y: 1), CGPoint(x: e.x, y: 1 - e.y))
    }

    /// The theme's colours as drawn: each carries the palette's alpha from the first stop to the last.
    static func stops(_ palette: SpacePalette) -> [(color: NSColor, location: Double)] {
        let scale = palette.vibrant ? CraTuning.shared.gradientAlphaScale : 1
        let n = palette.gradientColors.count
        return palette.gradientColors.enumerated().map { i, c in
            let t = n > 1 ? Double(i) / Double(n - 1) : 0
            let top = palette.gradientAlpha * (palette.vibrant ? CraTuning.shared.gradientAlphaTopScale : 1)
            let bottom = palette.gradientAlphaBottom * (palette.vibrant ? CraTuning.shared.gradientAlphaBottomScale : 1)
            let a = min(1, (top + (bottom - top) * t) * scale)
            let rgb = NSColor(c).usingColorSpace(.sRGB) ?? .gray
            return (rgb.withAlphaComponent(rgb.alphaComponent * a), t)
        }
    }

    static func fill(palette: SpacePalette, size: CGSize) -> LinearGradient {
        let colors = samples(palette)
        let stops = colors.enumerated().map { index, color in
            Gradient.Stop(color: Color(nsColor: color), location: Double(index) / Double(max(1, colors.count - 1)))
        }
        let end = SpaceGradient.unitEnd(width: size.width, height: size.height)
        return LinearGradient(stops: stops, startPoint: .topLeading, endPoint: UnitPoint(x: end.x, y: end.y))
    }
}
