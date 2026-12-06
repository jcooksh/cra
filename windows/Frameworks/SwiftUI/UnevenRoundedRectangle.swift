import CoreGraphics

public struct UnevenRoundedRectangle: InsettableShape {
    private let topLeading: CGFloat
    private let bottomLeading: CGFloat
    private let bottomTrailing: CGFloat
    private let topTrailing: CGFloat
    private let style: RoundedCornerStyle

    public init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0,
                bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0,
                style: RoundedCornerStyle = .continuous) {
        topLeading = topLeadingRadius
        bottomLeading = bottomLeadingRadius
        bottomTrailing = bottomTrailingRadius
        topTrailing = topTrailingRadius
        self.style = style
    }

    public func inset(by amount: CGFloat) -> InsetShape<UnevenRoundedRectangle> {
        InsetShape(base: self, insetAmount: amount)
    }

    public func path(in rect: CGRect) -> Path {
        guard !rect.isEmpty, !rect.isInfinite else { return Path() }
        let radii = [topTrailing, bottomTrailing, bottomLeading, topLeading].map { $0.isFinite ? max(0, $0) : 0 }
        let edges = [rect.height, rect.width, rect.height, rect.width]
        let factor = radii.indices.reduce(CGFloat(1)) { scale, index in
            let sum = radii[index] + radii[(index + 1) % radii.count]
            return sum > edges[index] ? min(scale, edges[index] / sum) : scale
        }
        let corners = [CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)]
        let directions = [CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1)]
        let tangent: CGFloat = style == .continuous ? 0.76 : 0.5522847498307936

        return Path { path in
            path.move(to: CGPoint(x: rect.minX + radii[3] * factor, y: rect.minY))
            for (index, corner) in corners.enumerated() {
                let radius = radii[index] * factor
                let into = directions[index]
                let out = directions[(index + 1) % directions.count]
                let control = radius * (1 - tangent)
                path.addLine(to: CGPoint(x: corner.x - radius * into.x, y: corner.y - radius * into.y))
                if radius > 0 {
                    path.addCurve(to: CGPoint(x: corner.x + radius * out.x, y: corner.y + radius * out.y),
                                  control1: CGPoint(x: corner.x - control * into.x, y: corner.y - control * into.y),
                                  control2: CGPoint(x: corner.x + control * out.x, y: corner.y + control * out.y))
                }
            }
            path.closeSubpath()
        }
    }
}
