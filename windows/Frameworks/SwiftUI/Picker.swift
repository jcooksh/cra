import AppKit

public struct Picker<SelectionValue: Hashable, Content: View>: View {
    let title: String
    let selection: Binding<SelectionValue>
    let content: Content
    private var hidesLabel = false
    private var style = PickerStyle.automatic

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

    public func pickerStyle(_ style: PickerStyle) -> Self {
        var copy = self
        copy.style = style
        return copy
    }

    func hostedPicker(at identity: HostedIdentity) -> HostedPicker {
        let selected = AnyHashable(selection.wrappedValue)
        let rows = content.hostedPresentation(at: identity.child()).map { children(in: $0, selected: selected) } ?? []
        let value = rows.first { $0.checked }?.title
        let label = hidesLabel ? value ?? title : value.map { "\(title): \($0)" } ?? title
        return HostedPicker(title: title, label: label + "  ▾", rows: rows, style: style)
    }

    private func children(in presentation: HostedPresentation, selected: AnyHashable, enabled inherited: Bool = true) -> [HostedMenuRow] {
        let enabled = inherited && !presentation.disabled
        if let tag = presentation.tag, let value = tag.base as? SelectionValue {
            let parts = presentation.menuLabel
            guard let title = parts.title else { return [] }
            return [.init(title: title, image: parts.image, checked: tag == selected,
                          action: { selection.wrappedValue = value }, enabled: enabled)]
        }
        switch presentation.content {
        case .list(let children), .group(let children):
            return children.compactMap(\.description).flatMap { self.children(in: $0, selected: selected, enabled: enabled) }
        case .section(let title, let content):
            return [.init(title: title)] + (content.map { children(in: $0, selected: selected, enabled: enabled) } ?? [])
        case .divider:
            return [.init(title: nil)]
        default:
            return []
        }
    }
}

struct HostedPicker {
    let title: String
    let label: String
    let rows: [HostedMenuRow]
    let style: PickerStyle
}

public enum PickerStyle { case automatic, inline, segmented }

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
