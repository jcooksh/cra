import AppKit

public struct Picker<SelectionValue: Hashable, Content: View>: View {
    let title: String
    let selection: Binding<SelectionValue>
    let content: Content
    private var hidesLabel = false

    public init(_ title: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.selection = selection
        self.content = content()
    }

    public var body: Never { fatalError("Picker is rendered by its host") }

    public func labelsHidden() -> Self {
        var copy = self
        copy.hidesLabel = true
        return copy
    }

    func hostedPicker(at identity: HostedIdentity) -> HostedPicker {
        let selected = AnyHashable(selection.wrappedValue)
        let rows = content.hostedPresentation(at: identity.child()).map { children(in: $0, selected: selected) } ?? []
        let value = rows.first { $0.selected }?.title
        let label = hidesLabel ? value ?? title : value.map { "\(title): \($0)" } ?? title
        return HostedPicker(title: label + "  ▾", rows: rows)
    }

    private func children(in presentation: HostedPresentation, selected: AnyHashable) -> [HostedPicker.Row] {
        switch presentation.content {
        case .text(let text):
            guard let tag = presentation.tag, let value = tag.base as? SelectionValue else { return [] }
            return [.init(title: text.string, selected: tag == selected, select: { selection.wrappedValue = value })]
        case .list(let children), .group(let children):
            return children.compactMap(\.description).flatMap { self.children(in: $0, selected: selected) }
        case .section(let title, let content):
            return [.init(title: title)] + (content.map { children(in: $0, selected: selected) } ?? [])
        case .divider:
            return [.init(title: nil)]
        default:
            return []
        }
    }
}

struct HostedPicker {
    struct Row {
        let title: String?
        var selected = false
        var select: (() -> Void)?
    }

    let title: String
    let rows: [Row]
}

public struct Section<Content: View>: View {
    let title: String
    let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: Never { fatalError("Section is rendered by its host") }
}

public struct Divider: View {
    public init() {}
    public var body: Never { fatalError("Divider is rendered by its host") }
}
