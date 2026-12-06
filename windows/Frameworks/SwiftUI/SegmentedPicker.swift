import AppKit

extension HostedPicker {
    func segmentedPresentation(at identity: HostedIdentity) -> HostedPresentation {
        let segments = rows.filter { $0.action != nil }
        let children = segments.enumerated().map { index, row in
            let position = HostedPosition.ordinal(index)
            let child = identity.child(position)
            let title = row.title ?? ""
            let ink = row.checked ? Color(nsColor: .selectedTextColor) : .primary
            let label: HostedButtonLabel
            if let icon = row.image {
                let content = HStack(spacing: 4) {
                    Image(nsImage: icon)
                    Text(title)
                }.foregroundStyle(ink)
                label = content.hostedPresentation(at: child).map(HostedButtonLabel.init) ?? .text(Text(title))
            } else if let rendered = Text(title).foregroundStyle(ink).hostedPresentation(at: child) {
                label = HostedButtonLabel(rendered)
            } else {
                label = .text(Text(title))
            }
            let background = row.checked ? Color.accentColor : Color(nsColor: .windowBackgroundColor)
            let surface = RoundedRectangle(cornerRadius: 4).fill(background).hostedPresentation(at: child.child())
            let button = HostedPresentation(content: .button(label, checked: nil, action: { row.action?() }),
                                            label: title, accessibilityTraits: row.checked ? .isSelected : [],
                                            disabled: !row.isSelectable, borderless: true)
            let segment = HostedPresentation(content: .background(button, surface), height: 24, minWidth: 26, maxWidth: .infinity)
            return HostedChild(position: position, description: segment)
        }
        return HostedPresentation(content: .stack(.horizontal(.center, 2), children), label: title)
    }
}
