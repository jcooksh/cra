import AppKit

/// A borderless button that runs a closure: SwiftUI's `Button { } label: { Image(…) }` with
/// `.buttonStyle(.plain)`, or a small push button with a title.
final class ClosureButton: NSButton {
    var onPress: () -> Void

    /// A plain glyph: no bezel, no hover, the symbol in `tint`.
    init(symbol: String, size: CGFloat, weight: NSFont.Weight = .regular, tint: NSColor = .labelColor, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        #if os(Windows)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
        #else
        image = SidebarSymbols.image(symbol, size: size, weight: weight)
        #endif
        contentTintColor = tint
        setButtonType(.momentaryChange)
        target = self
        #if os(Windows)
        action = Selector(ClosureButton.self) { $0.fire() }
        #else
        action = #selector(fire)
        #endif
        sizeToFit()
    }

    /// A push button with a title.
    init(title: String, controlSize: NSControl.ControlSize = .regular, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        self.controlSize = controlSize
        font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
        target = self
        #if os(Windows)
        action = Selector(ClosureButton.self) { $0.fire() }
        #else
        action = #selector(fire)
        #endif
        sizeToFit()
    }

    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    @objc
    #endif
    private func fire() { onPress() }
}
