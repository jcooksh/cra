import Foundation

public struct PositionedView<Content: View>: View {
    let content: Content
    let point: CGPoint

    public var body: Never { fatalError("PositionedView is rendered by its host") }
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

public extension View {
    func position(_ position: CGPoint) -> PositionedView<Self> {
        PositionedView(content: self, point: position)
    }

    func position(x: CGFloat = 0, y: CGFloat = 0) -> PositionedView<Self> {
        position(CGPoint(x: x, y: y))
    }

    func clipped(antialiased: Bool = false) -> RectangularClipView<Self> {
        RectangularClipView(content: self, antialiased: antialiased)
    }

    func blur(radius: CGFloat, opaque: Bool = false) -> BlurredView<Self> {
        BlurredView(content: self, radius: radius, opaque: opaque)
    }
}

enum HostedViewEffect {
    case position(CGPoint)
    case clip(antialiased: Bool)
    case blur(radius: CGFloat, opaque: Bool)
}
