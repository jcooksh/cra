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
