public extension View {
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
