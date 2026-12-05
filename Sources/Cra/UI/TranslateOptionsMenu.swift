import AppKit

/// What Arc's translate popover can do for the page (#310).
struct TranslateActions {
    var translate: (_ target: String?) -> Void = { _ in }
    var showOriginal: () -> Void = {}
    var neverTranslateSite: () -> Void = {}
    var languageSettings: () -> Void = {}
}

@MainActor
enum TranslateOptionsMenu {
    /// Arc's Options menu, under the button.
    static func makeMenu(state: PageTranslation, actions: TranslateActions) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let choose = NSMenuItem(title: "Choose Another Language", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for code in state.otherLanguages {
            let item = BlockMenuItem(title: PageTranslation.name(of: code)) { [actions] in actions.translate(code) }
            sub.addItem(item)
        }
        choose.submenu = sub
        choose.isEnabled = !sub.items.isEmpty
        m.addItem(choose)
        m.addItem(BlockMenuItem(title: "Never Translate This Site") { [actions] in actions.neverTranslateSite() })
        m.addItem(.separator())
        m.addItem(BlockMenuItem(title: "Language Settings") { [actions] in actions.languageSettings() })
        return m
    }
}
