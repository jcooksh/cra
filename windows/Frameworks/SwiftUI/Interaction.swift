public extension View {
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
