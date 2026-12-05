import Foundation

public struct GridItem {
    public enum Size {
        case fixed(CGFloat)
        case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity)
    }

    public var size: Size
    public var spacing: CGFloat?
    public var alignment: Alignment?

    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {
        self.size = size
        self.spacing = spacing
        self.alignment = alignment
    }
}

public struct LazyVGrid<Content: View>: View {
    let columns: [GridItem]
    let alignment: HorizontalAlignment
    let spacing: CGFloat
    let content: Content

    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                @ViewBuilder content: () -> Content) {
        self.columns = columns
        self.alignment = alignment
        self.spacing = max(0, spacing ?? 8)
        self.content = content()
    }

    public var body: Never { fatalError("LazyVGrid is rendered by its host") }
}

struct HostedGrid {
    let columns: [GridItem]
    let alignment: HorizontalAlignment
    let spacing: CGFloat

    var gaps: [CGFloat] { columns.dropLast().map { max(0, $0.spacing ?? 8) } }
    var flexible: Bool {
        columns.contains {
            if case .flexible = $0.size { return true }
            return false
        }
    }

    func widths(proposedWidth: CGFloat?, intrinsic: [CGFloat]) -> [CGFloat] {
        let limits = columns.map { column -> ClosedRange<CGFloat> in
            switch column.size {
            case .fixed(let width):
                let width = width.isFinite ? max(0, width) : 0
                return width...width
            case .flexible(let minimum, let maximum):
                let minimum = minimum.isFinite ? max(0, minimum) : 0
                return minimum...max(minimum, maximum.isNaN ? minimum : maximum)
            }
        }
        guard let proposedWidth, proposedWidth.isFinite else {
            return zip(limits, intrinsic).map { min($0.upperBound, max($0.lowerBound, $1)) }
        }

        let available = max(0, proposedWidth - gaps.reduce(0, +))
        let minimum = limits.reduce(0) { $0 + $1.lowerBound }
        if available <= minimum { return limits.map(\.lowerBound) }

        // Equalize unconstrained columns while honoring fixed tracks and the flexible bounds.
        func tracks(at share: CGFloat) -> [CGFloat] {
            limits.map { min($0.upperBound, max($0.lowerBound, share)) }
        }
        var lower: CGFloat = 0
        var upper = available
        for _ in 0..<32 {
            let share = (lower + upper) / 2
            if tracks(at: share).reduce(0, +) < available { lower = share }
            else { upper = share }
        }
        return tracks(at: upper)
    }
}
