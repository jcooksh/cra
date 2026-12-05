import AppKit
import Foundation

public struct ProposedViewSize: Equatable, Sendable {
    public var width: CGFloat?
    public var height: CGFloat?

    public init(width: CGFloat?, height: CGFloat?) {
        self.width = width
        self.height = height
    }

    public init(_ size: CGSize) { self.init(width: size.width, height: size.height) }

    public static let zero = Self(width: 0, height: 0)
    public static let unspecified = Self(width: nil, height: nil)
    public static let infinity = Self(width: .infinity, height: .infinity)

    public func replacingUnspecifiedDimensions(by size: CGSize = CGSize(width: 10, height: 10)) -> CGSize {
        CGSize(width: width ?? size.width, height: height ?? size.height)
    }
}

@MainActor
public struct NSViewRepresentableContext<Representable: NSViewRepresentable> {
    public let coordinator: Representable.Coordinator
    public let environment: EnvironmentValues
}

@preconcurrency @MainActor
public protocol NSViewRepresentable: View where Body == Never {
    associatedtype NSViewType: NSView
    associatedtype Coordinator = Void
    typealias Context = NSViewRepresentableContext<Self>

    func makeCoordinator() -> Coordinator
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ nsView: NSViewType, context: Context)
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize?
    static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator)
}

public extension NSViewRepresentable where Coordinator == Void {
    func makeCoordinator() {}
}

public extension NSViewRepresentable {
    var body: Never { fatalError("The host mounts the represented NSView directly") }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? { nil }

    static func dismantleNSView(_ nsView: NSViewType, coordinator: Coordinator) {}

    internal func hostedNativeView(at identity: HostedIdentity) -> HostedPresentation {
        HostedPresentation(content: .native(HostedNativeDescription(self, identity: identity)))
    }
}

struct HostedNativeDescription {
    struct Key: Equatable {
        let type: ObjectIdentifier
        let path: [HostedPosition]
    }

    let key: Key
    let value: Any
    let environment: EnvironmentValues
    let make: @MainActor (EnvironmentValues) -> HostedNativeInstance

    @MainActor init<R: NSViewRepresentable>(_ value: R, identity: HostedIdentity) {
        key = Key(type: ObjectIdentifier(R.self), path: identity.path)
        self.value = value
        environment = identity.environment
        make = { environment in
            let coordinator = value.makeCoordinator()
            let view = value.makeNSView(context: R.Context(coordinator: coordinator, environment: environment))
            return HostedNativeInstance(
                view: view,
                update: { newValue, environment in
                    guard let newValue = newValue as? R else { return }
                    newValue.updateNSView(view, context: R.Context(coordinator: coordinator, environment: environment))
                },
                measure: { newValue, proposal, environment in
                    guard let newValue = newValue as? R else { return nil }
                    return newValue.sizeThatFits(proposal, nsView: view,
                                                 context: R.Context(coordinator: coordinator, environment: environment))
                },
                dismantle: { R.dismantleNSView(view, coordinator: coordinator) }
            )
        }
    }

    func environment(disabled: Bool) -> EnvironmentValues {
        var effective = environment
        effective.isEnabled = effective.isEnabled && !disabled
        return effective
    }
}

struct HostedNativeInstance {
    let view: NSView
    let update: @MainActor (Any, EnvironmentValues) -> Void
    let measure: @MainActor (Any, ProposedViewSize, EnvironmentValues) -> CGSize?
    let dismantle: @MainActor () -> Void
}
