public extension View {
    func contentShape<S: Shape>(_ shape: S) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .contentShape { shape.path(in: $0) })
    }

    func accessibilityValue(_ value: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityValue(value))
    }

    func onSubmit(_ action: @escaping () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onSubmit(action))
    }

    func onHover(perform action: @escaping (Bool) -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onHover(action))
    }

    func allowsHitTesting(_ enabled: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .allowsHitTesting(enabled))
    }
}

public enum AccessibilityChildBehavior { case combine }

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

    func accessibilityElement(children: AccessibilityChildBehavior) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityChildren(children))
    }

    func accessibilityAddTraits(_ traits: AccessibilityTraits) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityTraits(traits))
    }

    func accessibilityAction(_ action: @escaping @MainActor () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityAction(action))
    }
}
