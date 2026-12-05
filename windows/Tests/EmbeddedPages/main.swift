import AppKit
#if os(Windows)
@testable import CraCEF
#endif

MainActor.assumeIsolated {
    let paneBounds = NSRect(x: 3, y: 8, width: 360, height: 220)
    #if os(Windows)
    let browser = CraBrowser(frame: .zero, url: nil, delegate: nil)
    let page = browser.containerView as! WindowsPageView
    let first = NSWindow()
    let second = NSWindow()
    let root = NSView(frame: paneBounds)
    let left = NSView(frame: paneBounds)
    let right = NSView(frame: paneBounds)
    let other = NSView(frame: paneBounds)
    first.contentView = root
    second.contentView = other
    root.addSubview(left)
    root.addSubview(right)
    left.addSubview(page)
    precondition(browser.hostWindow == nil)
    precondition(EmbeddedPages.webContentsView(in: root) === page)
    precondition(EmbeddedPages.webContentsView(in: right) == nil)
    precondition(EmbeddedPages.renderView(in: root) == nil && !EmbeddedPages.isHost(first))

    var parentAtUpdate: NSView?
    var windowAtUpdate: NSWindow?
    var hiddenAtUpdate = false
    var updates = 0
    page.startViewportUpdates { [weak page] in
        parentAtUpdate = page?.superview
        windowAtUpdate = page?.window
        hiddenAtUpdate = page?.isHiddenOrHasHiddenAncestor ?? true
        updates += 1
    }
    EmbeddedPages.place([page], in: paneBounds)
    precondition(page.frame == paneBounds && windowAtUpdate === first)

    let beforeHide = updates
    page.isHidden = true
    precondition(updates > beforeHide && hiddenAtUpdate && page.visibleRect.isEmpty)
    right.addSubview(page)
    precondition(parentAtUpdate === right && windowAtUpdate === first)
    precondition(EmbeddedPages.webContentsView(in: left) == nil && EmbeddedPages.webContentsView(in: right) === page)

    other.addSubview(page)
    precondition(parentAtUpdate === other && windowAtUpdate === second)
    let afterMove = updates
    first.updatePlatformState(isVisible: true, isKeyWindow: false)
    precondition(updates == afterMove)
    second.updatePlatformState(isVisible: true, isKeyWindow: false)
    precondition(updates > afterMove && windowAtUpdate === second)
    page.isHidden = false
    precondition(!hiddenAtUpdate && EmbeddedPages.webContentsView(in: other) === page)
    page.removeFromSuperview()
    precondition(windowAtUpdate == nil && EmbeddedPages.webContentsView(in: other) == nil)

    root.addSubview(page)
    precondition(windowAtUpdate === first)
    page.stopViewportUpdates()
    let stopped = updates
    first.updatePlatformState(isVisible: false, isKeyWindow: false)
    page.frame = paneBounds.insetBy(dx: 4, dy: 4)
    precondition(updates == stopped)
    print("PASS Windows embedded page identity, placement, hidden state, reparenting, and observer release")
    #else
    let page = NSView(frame: .zero)
    let pane = NSView(frame: paneBounds)
    pane.addSubview(page)
    EmbeddedPages.place([page], in: paneBounds)
    precondition(page.frame == paneBounds)
    precondition(EmbeddedPages.chromiumInsets(of: page) == nil)
    precondition(EmbeddedPages.webContentsView(in: pane) == nil)
    print("PASS macOS unmarked page placement")
    #endif
}
