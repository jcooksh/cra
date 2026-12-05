import Foundation

public extension View {
    func lineLimit(_ number: Int?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .lineLimit(number))
    }

    func lineSpacing(_ lineSpacing: CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .lineSpacing(lineSpacing))
    }
}
