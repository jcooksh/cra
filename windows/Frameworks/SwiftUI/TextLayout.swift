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

public struct ViewDimensions {
    public let width: CGFloat
    public let height: CGFloat

    public init(width: CGFloat = 0, height: CGFloat = 0) {
        self.width = width
        self.height = height
    }

    public subscript(guide: HorizontalAlignment) -> CGFloat {
        switch guide {
        case .leading: return 0
        case .center: return width / 2
        case .trailing: return width
        }
    }

    public subscript(guide: VerticalAlignment) -> CGFloat {
        switch guide {
        case .top: return 0
        case .center: return height / 2
        case .bottom, .firstTextBaseline: return height
        }
    }

    public subscript(explicit guide: HorizontalAlignment) -> CGFloat? { nil }
    public subscript(explicit guide: VerticalAlignment) -> CGFloat? { nil }
}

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

    func minimumScaleFactor(_ factor: CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func alignmentGuide(_ g: VerticalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func alignmentGuide(_ g: HorizontalAlignment, computeValue: @escaping (ViewDimensions) -> CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }
}
