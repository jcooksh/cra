import Foundation
import CoreGraphics

public enum NSColorSpace: Sendable { case sRGB, extendedSRGB, displayP3, genericRGB, genericGray }

/// The HWND painter consumes sRGB. Keep the source components as well so Cra
/// can read a group color in Display P3 without losing out-of-gamut values.
public struct NSColor: Equatable, Sendable {
    private struct Components: Equatable, Sendable {
        let red, green, blue: CGFloat
    }

    private final class Provider: Equatable, Sendable {
        let name: String?
        let resolve: @Sendable (NSAppearance) -> NSColor

        init(name: String?, resolve: @escaping @Sendable (NSAppearance) -> NSColor) {
            self.name = name
            self.resolve = resolve
        }
        static func == (lhs: Provider, rhs: Provider) -> Bool { lhs === rhs }
    }

    private var provider: Provider?
    private var dynamicColor: NSColor? { provider?.resolve(NSAppearance.currentDrawing()) }
    private let rgb: Components
    private var fixedAlpha: CGFloat
    private var fixedSpace: NSColorSpace = .sRGB
    private var sourceComponents: Components?

    public var red: CGFloat { dynamicColor?.red ?? rgb.red }
    public var green: CGFloat { dynamicColor?.green ?? rgb.green }
    public var blue: CGFloat { dynamicColor?.blue ?? rgb.blue }
    public var alpha: CGFloat { dynamicColor?.alpha ?? fixedAlpha }
    public var colorSpace: NSColorSpace { dynamicColor?.colorSpace ?? fixedSpace }
    public var redComponent: CGFloat { dynamicColor?.redComponent ?? sourceComponents?.red ?? rgb.red }
    public var greenComponent: CGFloat { dynamicColor?.greenComponent ?? sourceComponents?.green ?? rgb.green }
    public var blueComponent: CGFloat { dynamicColor?.blueComponent ?? sourceComponents?.blue ?? rgb.blue }
    public var whiteComponent: CGFloat { dynamicColor?.whiteComponent ?? sourceComponents?.red ?? rgb.red }

    public init(name: String?, dynamicProvider: @escaping @Sendable (NSAppearance) -> NSColor) {
        self.init(white: 0, alpha: 0)
        provider = Provider(name: name, resolve: dynamicProvider)
    }

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        rgb = Components(red: Self.unit(red), green: Self.unit(green), blue: Self.unit(blue))
        fixedAlpha = Self.unit(alpha)
    }

    public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: srgbRed, green: green, blue: blue, alpha: alpha)
    }

    public init(displayP3Red red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let source = Components(red: Self.unit(red), green: Self.unit(green), blue: Self.unit(blue))
        let r = Self.linear(source.red), g = Self.linear(source.green), b = Self.linear(source.blue)
        self.init(red: Self.gamma(1.2249402 * r - 0.2249402 * g),
                  green: Self.gamma(-0.0420570 * r + 1.0420570 * g),
                  blue: Self.gamma(-0.0196376 * r - 0.0786360 * g + 1.0982736 * b), alpha: alpha)
        sourceComponents = source
        fixedSpace = .displayP3
    }

    public init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        guard (0...1).contains(hue), saturation.isFinite, brightness.isFinite else {
            self.init(white: 0, alpha: alpha)
            return
        }
        let sector = (hue == 1 ? 0 : hue) * 6
        let index = Int(sector)
        let fraction = sector - CGFloat(index)
        let minimum = brightness * (1 - saturation)
        let falling = brightness * (1 - saturation * fraction)
        let rising = brightness * (1 - saturation * (1 - fraction))
        let components: (CGFloat, CGFloat, CGFloat) = switch index {
        case 0: (brightness, rising, minimum)
        case 1: (falling, brightness, minimum)
        case 2: (minimum, brightness, rising)
        case 3: (minimum, falling, brightness)
        case 4: (rising, minimum, brightness)
        default: (brightness, minimum, falling)
        }
        self.init(red: components.0, green: components.1, blue: components.2, alpha: alpha)
        if !(0...1).contains(saturation) || !(0...1).contains(brightness) {
            // Preserve the extended source components while the HWND painter uses bounded sRGB.
            sourceComponents = Components(red: components.0, green: components.1, blue: components.2)
        }
    }

    public init?(cgColor: CGColor) {
        // All current Windows CGColor values are representable as sRGB.
        self.init(red: cgColor.red, green: cgColor.green, blue: cgColor.blue, alpha: cgColor.alpha)
    }

    public init(colorSpace space: NSColorSpace, components: UnsafePointer<CGFloat>, count numberOfComponents: Int) {
        let r = numberOfComponents > 0 ? components[0] : 0
        let g = numberOfComponents > 1 ? components[1] : r
        let b = numberOfComponents > 2 ? components[2] : r
        let a = numberOfComponents > 3 ? components[3] : (numberOfComponents == 2 ? components[1] : 1)
        switch space {
        case .displayP3:
            self.init(displayP3Red: r, green: g, blue: b, alpha: a)
        case .genericGray:
            self.init(white: r, alpha: a)
            fixedSpace = .genericGray
        default:
            self.init(red: r, green: g, blue: b, alpha: a)
            fixedSpace = space
            if space == .extendedSRGB {
                sourceComponents = Components(red: r, green: g, blue: b)
            }
        }
    }

    public init(patternImage image: NSImage) {
        self.init(white: 0.5, alpha: 0.1)
    }

    public var hueComponent: CGFloat { hsbComponents.hue }
    public var saturationComponent: CGFloat { hsbComponents.saturation }
    public var brightnessComponent: CGFloat { hsbComponents.brightness }

    public func getHue(_ hue: UnsafeMutablePointer<CGFloat>?, saturation: UnsafeMutablePointer<CGFloat>?,
                       brightness: UnsafeMutablePointer<CGFloat>?, alpha: UnsafeMutablePointer<CGFloat>?) {
        let color = dynamicColor ?? self
        let hsb = color.hsbComponents
        hue?.pointee = hsb.hue
        saturation?.pointee = hsb.saturation
        brightness?.pointee = hsb.brightness
        alpha?.pointee = color.alpha
    }

    private var hsbComponents: (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        if let dynamicColor { return dynamicColor.hsbComponents }
        let components = sourceComponents ?? rgb
        let (red, green, blue) = (components.red, components.green, components.blue)
        let brightness = max(red, green, blue)
        let chroma = brightness - min(red, green, blue)
        guard chroma > 0, brightness > 0 else { return (0, 0, brightness) }

        let sector: CGFloat
        if brightness == red { sector = (green - blue) / chroma }
        else if brightness == green { sector = (blue - red) / chroma + 2 }
        else { sector = (red - green) / chroma + 4 }
        let hue = (sector <= 0 ? sector + 6 : sector) / 6
        return (hue, chroma / brightness, brightness)
    }

    public func setFill() { NSGraphicsContext.current?.cgContext.setFillColor(cgColor) }
    public func setStroke() { NSGraphicsContext.current?.cgContext.setStrokeColor(cgColor) }
    public func set() {
        setFill()
        setStroke()
    }

    public var cgColor: CGColor {
        dynamicColor?.cgColor ?? CGColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: fixedAlpha)
    }
    public var alphaComponent: CGFloat { alpha }
    public static let clear = NSColor(white: 0, alpha: 0)
    public static let black = NSColor(white: 0, alpha: 1)
    public static let gray = NSColor(white: 0.5, alpha: 1)
    public static let white = NSColor(white: 1, alpha: 1)

    public func withAlphaComponent(_ alpha: CGFloat) -> NSColor {
        if let provider {
            return NSColor(name: provider.name) { provider.resolve($0).withAlphaComponent(alpha) }
        }
        var copy = self
        copy.fixedAlpha = Self.unit(alpha)
        return copy
    }

    @_spi(WindowsDrawing)
    public func multiplyingAlpha(by factor: CGFloat) -> NSColor {
        if let provider {
            return NSColor(name: provider.name) { provider.resolve($0).multiplyingAlpha(by: factor) }
        }
        return withAlphaComponent(fixedAlpha * factor)
    }

    public func usingColorSpace(_ target: NSColorSpace) -> NSColor? {
        if let dynamicColor { return dynamicColor.usingColorSpace(target) }
        if target == fixedSpace { return self }
        switch target {
        case .sRGB, .extendedSRGB:
            var out = NSColor(red: red, green: green, blue: blue, alpha: alpha)
            out.fixedSpace = target
            return out
        case .displayP3:
            if colorSpace == .genericRGB {
                let r = Self.genericLinear(redComponent), g = Self.genericLinear(greenComponent), b = Self.genericLinear(blueComponent)
                return NSColor(displayP3Red: Self.gamma(0.846736 * r + 0.146576 * g + 0.006844 * b),
                               green: Self.gamma(0.052772 * r + 0.915605 * g + 0.031521 * b),
                               blue: Self.gamma(0.017312 * r + 0.066883 * g + 0.916064 * b), alpha: alpha)
            }
            let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
            return NSColor(displayP3Red: Self.gamma(0.82246197 * r + 0.17753803 * g),
                           green: Self.gamma(0.03319420 * r + 0.96680580 * g),
                           blue: Self.gamma(0.01708263 * r + 0.07239744 * g + 0.91051993 * b), alpha: alpha)
        case .genericRGB:
            let r = Self.linear(redComponent), g = Self.linear(greenComponent), b = Self.linear(blueComponent)
            if colorSpace == .genericGray {
                return NSColor(generic: Components(red: whiteComponent, green: whiteComponent, blue: whiteComponent), alpha: alpha)
            }
            // Linear RGB to the D50 Generic RGB profile used by AppKit's blend operation.
            let rgb: Components
            if colorSpace == .displayP3 {
                rgb = Components(red: Self.genericGamma(1.192945 * r - 0.190803 * g - 0.002347 * b),
                                 green: Self.genericGamma(-0.068152 * r + 1.105826 * g - 0.037542 * b),
                                 blue: Self.genericGamma(-0.017568 * r - 0.077132 * g + 1.094412 * b))
            } else {
                rgb = Components(red: Self.genericGamma(0.974849 * r + 0.027310 * g - 0.002151 * b),
                                 green: Self.genericGamma(-0.020015 * r + 1.054192 * g - 0.034224 * b),
                                 blue: Self.genericGamma(0.001684 * r + 0.001557 * g + 0.996743 * b))
            }
            return NSColor(generic: rgb, alpha: alpha)
        case .genericGray:
            // Generic Gray uses D50 luminance and the ICC u8Fixed8 gamma 0x01cd.
            let r = Self.linear(redComponent), g = Self.linear(greenComponent), b = Self.linear(blueComponent)
            let y: CGFloat
            switch colorSpace {
            case .genericRGB:
                y = 0.241913 * Self.genericLinear(redComponent) + 0.673630 * Self.genericLinear(greenComponent)
                    + 0.084457 * Self.genericLinear(blueComponent)
            case .displayP3:
                y = 0.24120 * r + 0.69224 * g + 0.06656 * b
            default:
                y = 0.22249 * r + 0.71688 * g + 0.06063 * b
            }
            let white = Self.genericGamma(y)
            var color = NSColor(white: Self.gamma(y), alpha: alpha)
            color.sourceComponents = Components(red: white, green: white, blue: white)
            color.fixedSpace = .genericGray
            return color
        }
    }

    private init(generic rgb: Components, alpha: CGFloat) {
        let r = Self.genericLinear(rgb.red), g = Self.genericLinear(rgb.green), b = Self.genericLinear(rgb.blue)
        self.init(red: Self.gamma(1.025252 * r - 0.026562 * g + 0.001301 * b),
                  green: Self.gamma(0.019408 * r + 0.948043 * g + 0.032593 * b),
                  blue: Self.gamma(-0.001763 * r - 0.001436 * g + 1.003215 * b), alpha: alpha)
        sourceComponents = rgb
        fixedSpace = .genericRGB
    }

    public func blended(withFraction fraction: CGFloat, of other: NSColor) -> NSColor? {
        guard let a = usingColorSpace(.genericRGB), let b = other.usingColorSpace(.genericRGB) else { return nil }
        let f = Self.unit(fraction)
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + f * (y - x) }
        return NSColor(generic: Components(red: mix(a.redComponent, b.redComponent),
                                           green: mix(a.greenComponent, b.greenComponent),
                                           blue: mix(a.blueComponent, b.blueComponent)), alpha: mix(a.alpha, b.alpha))
    }

    private static func genericGamma(_ value: CGFloat) -> CGFloat { pow(unit(value), 256.0 / 461.0) }
    private static func genericLinear(_ value: CGFloat) -> CGFloat { pow(unit(value), 461.0 / 256.0) }

    private static func linear(_ value: CGFloat) -> CGFloat {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func gamma(_ linear: CGFloat) -> CGFloat {
        let value = unit(linear)
        return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    private static func unit(_ component: CGFloat) -> CGFloat {
        component.isFinite ? min(1, max(0, component)) : 0
    }
}
