import AppKit

/// Arc 1.170's Site Control Center: the sliders button at the end of the toolbar and of the
/// sidebar's URL pill (SiteControlCenterView in ARC_SiteControlCenter). Geometry and colours
/// were read from Arc's accessibility tree and captures of the open popover (26 Oct 2026):
/// a 236 pt column, a row of four 48×32 action buttons, "Extensions" with a 4-column grid of
/// 48×32 tiles (pinned first, then by name, then "+"), "Settings" rows of 208×33 and a footer
/// with the connection state and a More menu. Arc 1.172.2 (17 Nov 2026, #478): the actions are
/// Share, New Boost, Capture and Capture Full Page; a site with boosts gets a "Boosts" section
/// before Settings, one row each (a click turns it on or off, the chevron edits it); the More
/// menu has Manage Boosts… and New Boost…. A tile's 14 pt badge pins it to the toolbar:
/// filled for pinned extensions, grey on hover for the others.
struct SiteControlCenterActions {
    /// Gets the Share button, to hang the share list from.
    var share: (NSView) -> Void = { _ in }
    var copyURL: () -> Void = {}
    var capture: () -> Void = {}
    var captureFullPage: () -> Void = {}
    var runExtension: (String) -> Void = { _ in }
    var addExtension: () -> Void = {}
    var manageExtensions: () -> Void = {}
    var clearCache: () -> Void = {}
    var clearCookies: () -> Void = {}
    /// Cra's "Clear Site Data" (#853): everything the page's origin keeps, then a reload past the cache.
    var clearSiteData: () -> Void = {}
    var siteSettings: () -> Void = {}
    /// The lock: the page's certificate. nil without one (http, Chromium's pages).
    var showCertificate: (() -> Void)?
    /// A WebKit page's "Learn more" (docs/protected-media.md).
    var learnAboutProtectedMedia: () -> Void = {}
    /// The Safari's Engine row's click, with the row as it stood (SafariEngineRow says what each does).
    var pressSafariEngine: (SafariEngineRow) -> Void = { _ in }
    /// Arc's New Boost, in the second action slot and the More menu; nil where a page can't be
    /// boosted (not a website, or Boosts off in Settings), and Copy URL takes the slot.
    var newBoost: (() -> Void)?
    /// A row's chevron: that boost in the editor.
    var editBoost: (UUID) -> Void = { _ in }
    /// A row's click: the boost on or off.
    var toggleBoost: (UUID) -> Void = { _ in }
    /// The Boosts header's Manage and the More menu's Manage Boosts…: Library ▸ Boosts.
    var manageBoosts: () -> Void = {}
}

@MainActor
enum SiteControlCenterMenu {
    /// The menu, its rows from SiteMoreMenu. New Boost… is off without a page that takes a boost.
    static func makeMenu(_ actions: SiteControlCenterActions) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for group in SiteMoreMenu.groups {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for row in group {
                let run: () -> Void
                switch row {
                case .clearCache: run = actions.clearCache
                case .clearCookies: run = actions.clearCookies
                case .clearSiteData: run = actions.clearSiteData
                case .manageBoosts: run = actions.manageBoosts
                case .newBoost: run = { actions.newBoost?() }
                case .manageExtensions: run = actions.manageExtensions
                case .addExtension: run = actions.addExtension
                case .allSiteSettings: run = actions.siteSettings
                }
                let item = BlockMenuItem(title: row.title, action: run)
                if row == .newBoost { item.isEnabled = actions.newBoost != nil }
                menu.addItem(item)
            }
        }
        return menu
    }
}

final class BlockMenuItem: NSMenuItem {
    private let block: () -> Void
    init(title: String, action: @escaping () -> Void) {
        block = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { block() }
    /// What a pick runs (SiteMoreButton.debugPick).
    func perform() { block() }
}
