@_spi(WindowsHosting) import AppKit
import Foundation

public protocol Gesture {
    associatedtype Value
    var dragGesture: DragGesture { get }
}

public struct DragGesture: Gesture {
    public struct Value {
        public let time: Date
        public let location: CGPoint
        public let startLocation: CGPoint

        public var translation: CGSize {
            CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y)
        }
    }

    public var minimumDistance: CGFloat
    public var coordinateSpace: CoordinateSpace
    private var changes: [@MainActor (Value) -> Void] = []
    private var endings: [@MainActor (Value) -> Void] = []

    public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {
        self.minimumDistance = minimumDistance
        self.coordinateSpace = coordinateSpace
    }

    public var dragGesture: DragGesture { self }

    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var result = self
        result.changes.append(action)
        return result
    }

    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> DragGesture {
        var result = self
        result.endings.append(action)
        return result
    }

    func native(spaces: [AnyHashable: HostedCoordinateSpace]) -> HostedDragAction {
        func value(start: CGPoint, location: CGPoint, timestamp: TimeInterval) -> Value {
            Value(time: Date(timeIntervalSinceNow: timestamp - ProcessInfo.processInfo.systemUptime),
                  location: location, startLocation: start)
        }
        return HostedDragAction(minimumDistance: minimumDistance, location: { view, point in
            let anchor: NSView
            switch coordinateSpace {
            case .local:
                anchor = view
            case .global:
                var root = view
                while !(root is HostingGeometryRoot), let parent = root.superview { root = parent }
                anchor = root
            case .named(let name):
                anchor = spaces[name]?.view ?? view
            }
            let local = anchor.convert(point, from: nil)
            return CGPoint(x: local.x - anchor.bounds.minX,
                           y: anchor.isFlipped ? local.y - anchor.bounds.minY : anchor.bounds.maxY - local.y)
        }, changed: { start, location, time in
            let next = value(start: start, location: location, timestamp: time)
            for update in changes { update(next) }
        }, ended: { start, location, time in
            let next = value(start: start, location: location, timestamp: time)
            for end in endings { end(next) }
        })
    }
}

public struct DragGestureView<Content: View>: View {
    let content: Content
    let recognizer: DragGesture

    public var body: Never { fatalError("DragGestureView is rendered by its host") }
}

public extension View {
    func gesture<T: Gesture>(_ gesture: T) -> DragGestureView<Self> {
        DragGestureView(content: self, recognizer: gesture.dragGesture)
    }
}
