import AppKit
import SwiftUI

@MainActor
func checkColorBridge() -> [(Bool, String)] {
    // Reference components from native AppKit/ColorSync for these input colors.
    func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.002 }
    func matches(_ color: NSColor?, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat) -> Bool {
        guard let color else { return false }
        return close(color.redComponent, red) && close(color.greenComponent, green)
            && close(color.blueComponent, blue) && close(color.alphaComponent, alpha)
    }
    let palette = Color(.sRGB, red: 0.2, green: 0.7, blue: 0.4, opacity: 0.8)
    let source = NSColor(palette)
    let wide = NSColor(displayP3Red: 1, green: 0.1, blue: 0, alpha: 0.6)
    let faded = NSColor(Color(nsColor: wide).opacity(0.5))
    let tint = NSColor(srgbRed: 0.8, green: 0.1, blue: 0.6, alpha: 0.3)
    return [
        (matches(source.usingColorSpace(.sRGB), 0.2, 0.7, 0.4, 0.8), "SwiftUI palette color reaches AppKit with all four channels"),
        (matches(source.usingColorSpace(.displayP3), 0.36038, 0.69024, 0.42882, 0.8), "Palette converts from sRGB to Display P3"),
        (matches(faded.usingColorSpace(.displayP3), 1, 0.1, 0, 0.3), "P3 group color keeps its original components through opacity"),
        (matches(wide.usingColorSpace(.sRGB), 1, 0, 0, 0.6), "Out-of-gamut color maps to the sRGB painter"),
        (close(source.usingColorSpace(.genericGray)?.whiteComponent ?? -1, 0.54610), "Toolbar brightness uses generic gray"),
        (matches(source.blended(withFraction: 0.25, of: tint)?.usingColorSpace(.sRGB),
                 0.38678, 0.55821, 0.45262, 0.675), "Tooltip blend matches native AppKit calibrated RGB")
    ]
}
