import Foundation

public struct PositionedView<Content: View>: View {
    let content: Content
    let point: CGPoint

    public var body: Never { fatalError("PositionedView is rendered by its host") }
}

public struct RotatedView<Content: View>: View {
    let content: Content
    let angle: Angle
    let anchor: UnitPoint

    public var body: Never { fatalError("RotatedView is rendered by its host") }
}

public struct RectangularClipView<Content: View>: View {
    let content: Content
    let antialiased: Bool

    public var body: Never { fatalError("RectangularClipView is rendered by its host") }
}

public struct BlurredView<Content: View>: View {
    let content: Content
    let radius: CGFloat
    let opaque: Bool

    public var body: Never { fatalError("BlurredView is rendered by its host") }
}

public enum BlendMode: Equatable, Hashable, Sendable {
    case normal, darken, multiply, colorBurn, plusDarker
    case lighten, screen, colorDodge, plusLighter
    case overlay, softLight, hardLight, difference, exclusion
    case hue, saturation, color, luminosity
    case sourceAtop, destinationOver, destinationOut
}

public struct RedactionReasons: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let placeholder = Self(rawValue: 1 << 0)
    public static let privacy = Self(rawValue: 1 << 1)
}

public struct EquatableView<Content: View & Equatable>: View {
    public let content: Content
    public init(content: Content) { self.content = content }
    public var body: Content { content }
}

public extension View {
    func position(_ position: CGPoint) -> PositionedView<Self> {
        PositionedView(content: self, point: position)
    }

    func position(x: CGFloat = 0, y: CGFloat = 0) -> PositionedView<Self> {
        position(CGPoint(x: x, y: y))
    }

    func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> RotatedView<Self> {
        RotatedView(content: self, angle: angle, anchor: anchor)
    }

    func rotation3DEffect(_ angle: Angle, axis: (x: CGFloat, y: CGFloat, z: CGFloat),
                          anchor: UnitPoint = .center, anchorZ: CGFloat = 0,
                          perspective: CGFloat = 1) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func clipped(antialiased: Bool = false) -> RectangularClipView<Self> {
        RectangularClipView(content: self, antialiased: antialiased)
    }

    func blur(radius: CGFloat, opaque: Bool = false) -> BlurredView<Self> {
        BlurredView(content: self, radius: radius, opaque: opaque)
    }

    func blendMode(_ blendMode: BlendMode) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func compositingGroup() -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func saturation(_ amount: Double) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func hidden() -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .opacity(0))
    }

    func preferredColorScheme(_ colorScheme: ColorScheme?) -> ModifiedView<Self> {
        if let colorScheme {
            return ModifiedView(content: self, modifier: .environmentValue { $0.colorScheme = colorScheme })
        }
        return ModifiedView(content: self, modifier: .noop)
    }

    func presentationBackground<S: ShapeStyle>(_ style: S) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func tint(_ tint: Color?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func ignoresSafeArea(_ regions: SafeAreaRegions = .all, edges: Edge.Set = .all) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func redacted(reason: RedactionReasons) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }
}

public extension View where Self: Equatable {
    func equatable() -> EquatableView<Self> {
        EquatableView(content: self)
    }
}

enum HostedViewEffect {
    case position(CGPoint)
    case rotation(Angle, anchor: UnitPoint)
    case clip(antialiased: Bool)
    case blur(radius: CGFloat, opaque: Bool)
}
