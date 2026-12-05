import Foundation

public extension View {
    func lineLimit(_ number: Int?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .lineLimit(number))
    }

    func lineSpacing(_ lineSpacing: CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .lineSpacing(lineSpacing))
    }
}

public enum TextSelection { case enabled, disabled }

public extension View {
    func textSelection(_ selection: TextSelection) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .textSelection(selection == .enabled))
    }

    func truncationMode(_ mode: Text.TruncationMode) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .truncation(mode))
    }

    func underline(_ isActive: Bool = true) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .underline(isActive))
    }
}
