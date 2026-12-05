import AppKit
import Foundation

public enum CoordinateSpace: Hashable {
    case global, local, named(AnyHashable)
}

public struct GeometryProxy: Equatable {
    public let size: CGSize
    private let globalFrame: CGRect
    private let namedFrames: [AnyHashable: CGRect]

    @MainActor init(_ view: NSView, spaces: [AnyHashable: HostedCoordinateSpace]) {
        size = view.bounds.size
        func frame(relativeTo ancestor: NSView) -> CGRect {
            let rect = view.convert(view.bounds, to: ancestor)
            let bounds = ancestor.bounds
            return CGRect(x: rect.minX - bounds.minX,
                          y: ancestor.isFlipped ? rect.minY - bounds.minY : bounds.maxY - rect.maxY,
                          width: rect.width, height: rect.height)
        }
        var root = view
        while !(root is HostingGeometryRoot), let parent = root.superview { root = parent }
        globalFrame = frame(relativeTo: root)
        namedFrames = spaces.compactMapValues { $0.view.map(frame(relativeTo:)) }
    }

    public func frame(in coordinateSpace: CoordinateSpace) -> CGRect {
        switch coordinateSpace {
        case .global: return globalFrame
        case .named(let name): return namedFrames[name] ?? CGRect(origin: .zero, size: size)
        case .local: return CGRect(origin: .zero, size: size)
        }
    }
}

protocol HostingGeometryRoot: AnyObject {}
final class HostedCoordinateSpace {
    weak var view: NSView?
}

public struct GeometryReader<Content: View>: View {
    let content: (GeometryProxy) -> Content
    @State var geometry: GeometryProxy?

    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) { self.content = content }
    public var body: Never { fatalError("GeometryReader is rendered by its host") }
}

public struct CoordinateSpaceView<Content: View>: View {
    let content: Content
    let space: CoordinateSpace
    public var body: Never { fatalError("CoordinateSpaceView is rendered by its host") }
}

public struct GeometryObservationView<Content: View, Value: Equatable>: View {
    let content: Content
    let transform: (GeometryProxy) -> Value
    let action: (Value) -> Void

    public var body: Never { fatalError("GeometryObservationView is rendered by its host") }
}

public extension View {
    func coordinateSpace(_ space: CoordinateSpace) -> CoordinateSpaceView<Self> {
        CoordinateSpaceView(content: self, space: space)
    }

    func onGeometryChange<Value: Equatable>(for type: Value.Type, of transform: @escaping (GeometryProxy) -> Value,
                                            action: @escaping (Value) -> Void) -> GeometryObservationView<Self, Value> {
        GeometryObservationView(content: self, transform: transform, action: action)
    }
}

@MainActor final class GeometryReading<Value: Equatable> {
    private var previous: Value?

    func deliver(_ value: Value, to action: (Value) -> Void) {
        guard previous != value else { return }
        previous = value
        action(value)
    }
}
