import AppKit

public struct Menu<Label: View, Content: View>: View {
    let label: Label
    let content: Content

    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.content = content()
    }

    public var body: Never { fatalError("Menu is rendered by its host") }
}

public extension Menu where Label == Text {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

public enum MenuStyle {
    case automatic, button, borderlessButton
}

public enum Visibility {
    case automatic, visible, hidden
}

public extension View {
    func contextMenu<Items: View>(@ViewBuilder menuItems: () -> Items) -> ContextMenuView<Self, Items> {
        ContextMenuView(content: self, items: menuItems())
    }

    func menuStyle(_ style: MenuStyle) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .menuStyle(style))
    }

    func menuIndicator(_ visibility: Visibility) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .menuIndicator(visibility))
    }
}

public struct ContextMenuView<Content: View, Items: View>: View {
    let content: Content
    let items: Items

    public var body: Never { fatalError("Context menu is rendered by its host") }
}

struct HostedMenu {
    let label: HostedPresentation
    let rows: [HostedMenuRow]
    var indicator = Visibility.automatic

    var buttonLabel: HostedButtonLabel {
        guard indicator != .hidden else { return HostedButtonLabel(label) }
        if case .text(var title) = label.content {
            title.string += "  ▾"
            return .text(title)
        }
        let description = HostedPresentation(content: .stack(.horizontal(.center, 4), [
            HostedChild(position: .ordinal(0), description: label),
            HostedChild(position: .ordinal(1), description: HostedPresentation(content: .text(Text("▾"))))
        ]))
        return .content(description)
    }
}

struct HostedMenuRow {
    let title: String?
    var image: NSImage?
    var checked = false
    var action: (() -> Void)?
    var submenu: [HostedMenuRow] = []
    var enabled = true

    var isSelectable: Bool {
        enabled && (action != nil || submenu.contains(where: \.isSelectable))
    }

    static func rows(in presentation: HostedPresentation, enabled inherited: Bool = true) -> [Self] {
        let enabled = inherited && !presentation.disabled
        switch presentation.content {
        case .list(let children), .group(let children):
            return children.compactMap(\.description).flatMap { rows(in: $0, enabled: enabled) }
        case .divider:
            return [.init(title: nil)]
        case .section(let title, let content):
            return [.init(title: title)] + (content.map { rows(in: $0, enabled: enabled) } ?? [])
        case .button(let label, let checked, let action):
            let parts = label.menuLabel
            return [.init(title: parts.title ?? presentation.label ?? "", image: parts.image,
                          checked: checked == true, action: action, enabled: enabled)]
        case .menu(let menu):
            let parts = menu.label.menuLabel
            return [.init(title: parts.title ?? presentation.label ?? "", image: parts.image,
                          submenu: menu.rows, enabled: enabled)]
        case .picker(let picker) where picker.style == .inline:
            return picker.rows.map { row in
                var row = row
                row.enabled = row.enabled && enabled
                return row
            }
        case .picker(let picker):
            return [.init(title: picker.title, submenu: picker.rows, enabled: enabled)]
        default:
            return []
        }
    }
}

extension HostedPresentation {
    var menuLabel: (title: String?, image: NSImage?) {
        switch content {
        case .text(let text): return (text.string, nil)
        case .image(let image): return (image.image?.accessibilityDescription, image.image)
        case .list(let children), .group(let children), .stack(_, let children):
            let parts = children.compactMap(\.description).map(\.menuLabel)
            return (parts.compactMap(\.title).first, parts.compactMap(\.image).first)
        case .overlay(let base, _, _), .background(let base, _):
            return base?.menuLabel ?? (nil, nil)
        default: return (label, nil)
        }
    }
}

extension HostedButtonLabel {
    var menuLabel: (title: String?, image: NSImage?) {
        switch self {
        case .text(let title): return (title.string, nil)
        case .image(let image): return (image.image?.accessibilityDescription, image.image)
        case .content(let presentation): return presentation.menuLabel
        }
    }
}
