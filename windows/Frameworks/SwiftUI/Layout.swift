import CoreGraphics

@MainActor
public struct LayoutSubview {
    private let measure: (ProposedViewSize) -> CGSize
    private let position: (CGPoint, UnitPoint, ProposedViewSize) -> Void

    init(measure: @escaping (ProposedViewSize) -> CGSize,
         position: @escaping (CGPoint, UnitPoint, ProposedViewSize) -> Void) {
        self.measure = measure
        self.position = position
    }

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        measure(proposal)
    }

    public func place(at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {
        self.position(position, anchor, proposal)
    }
}

@MainActor
public struct LayoutSubviews: RandomAccessCollection {
    public typealias Element = LayoutSubview
    public typealias Index = Int

    private let items: [LayoutSubview]

    init(_ items: [LayoutSubview] = []) {
        self.items = items
    }

    public var startIndex: Int { items.startIndex }
    public var endIndex: Int { items.endIndex }

    public subscript(position: Int) -> LayoutSubview {
        items[position]
    }
}

@preconcurrency @MainActor
public protocol Layout {
    associatedtype Cache = Void
    typealias Subviews = LayoutSubviews

    func makeCache(subviews: Self.Subviews) -> Self.Cache
    func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews)
    func sizeThatFits(proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache) -> CGSize
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Self.Subviews, cache: inout Self.Cache)
}

public extension Layout where Cache == Void {
    func makeCache(subviews: Self.Subviews) -> Void {}
}

public extension Layout {
    func updateCache(_ cache: inout Self.Cache, subviews: Self.Subviews) {}

    func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> LayoutView<Self, V> {
        LayoutView(layout: self, content: content())
    }
}

public struct LayoutView<L: Layout, Content: View>: View {
    let layout: L
    let content: Content

    public var body: some View {
        HStack(spacing: 6) {
            content
        }
    }
}
