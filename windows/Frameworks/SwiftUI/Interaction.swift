import CoreGraphics
import Foundation
import UniformTypeIdentifiers

public extension UTType {
    @_disfavoredOverload
    static var fileURL: UTType { UTType(exportedAs: "public.file-url") }
}

public final class DropItemProvider: @unchecked Sendable {
    private let url: URL?

    public init(url: URL? = nil) {
        self.url = url
    }

    @discardableResult
    public func loadObject(ofClass aClass: URL.Type,
                           completionHandler: @escaping (URL?, (any Error)?) -> Void) -> Bool {
        completionHandler(url, nil)
        return url != nil
    }
}

public enum HoverPhase: Equatable, Sendable {
    case active(CGPoint)
    case ended
}

public struct KeyPress: Sendable {
    public enum Result: Equatable, Sendable {
        case handled, ignored
    }

    public struct Phases: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let down = Self(rawValue: 1 << 0)
        public static let `repeat` = Self(rawValue: 1 << 1)
        public static let up = Self(rawValue: 1 << 2)
        public static let all: Self = [.down, .repeat, .up]
    }

    public let key: KeyEquivalent
    public let characters: String
    public let modifiers: EventModifiers
    public let phase: Phases

    public init(key: KeyEquivalent, characters: String = "", modifiers: EventModifiers = [], phase: Phases = .down) {
        self.key = key
        self.characters = characters
        self.modifiers = modifiers
        self.phase = phase
    }
}

public struct PointerStyle: Equatable, Sendable {
    let kind: Int
    public static let `default` = PointerStyle(kind: 0)
    public static let link = PointerStyle(kind: 1)
    public static let grabIdle = PointerStyle(kind: 2)
    public static let grabActive = PointerStyle(kind: 3)
    public static let horizontalText = PointerStyle(kind: 4)
    public static let verticalText = PointerStyle(kind: 5)
    public static let rectSelection = PointerStyle(kind: 6)
}

public extension View {
    func contentShape<S: Shape>(_ shape: S) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .contentShape { shape.path(in: $0) })
    }

    func accessibilityValue(_ value: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityValue(value))
    }

    func accessibilityIdentifier(_ identifier: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func accessibilityLabel(_ label: Text) -> ModifiedView<Self> {
        accessibilityLabel(label.string)
    }

    func onSubmit(_ action: @escaping () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onSubmit(action))
    }

    func onHover(perform action: @escaping (Bool) -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onHover(action))
    }

    func onContinuousHover(coordinateSpace: CoordinateSpace = .local,
                           perform action: @escaping @MainActor (HoverPhase) -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onHover { inside in
            MainActor.assumeIsolated {
                action(inside ? .active(.zero) : .ended)
            }
        })
    }

    func onExitCommand(perform action: (() -> Void)?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func onKeyPress(_ key: KeyEquivalent, phases: KeyPress.Phases = [.down, .repeat],
                    action: @escaping () -> KeyPress.Result) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func onKeyPress(phases: KeyPress.Phases = [.down, .repeat],
                    action: @escaping (KeyPress) -> KeyPress.Result) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func pointerStyle(_ style: PointerStyle?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?,
                perform action: @escaping ([DropItemProvider]) -> Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func dropDestination<T: Transferable>(for payloadType: T.Type = T.self,
                                          action: @escaping ([T], CGPoint) -> Bool,
                                          isTargeted: @escaping (Bool) -> Void = { _ in }) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func allowsHitTesting(_ enabled: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .allowsHitTesting(enabled))
    }
}

public enum AccessibilityChildBehavior: Equatable, Sendable { case combine, contain, ignore }

public struct AccessibilityTraits: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let isButton = AccessibilityTraits(rawValue: 1)
    public static let isSelected = AccessibilityTraits(rawValue: 1 << 1)
}

public extension View {
    func onTapGesture(count: Int = 1, perform action: @escaping @MainActor () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .tap(count: max(1, count), action: action))
    }

    func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityChildren(children))
    }

    func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityTraits(traits))
    }

    func accessibilityAction(_ action: @escaping @MainActor () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityAction(action))
    }
}
