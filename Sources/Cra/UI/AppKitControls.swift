import AppKit

extension NSView {
    /// DevTools (and a page) are Chromium child windows of the main window. After a click in one,
    /// AppKit treated the next click on the main window as the one that activates it, and a toolbar
    /// button needed a second click (GitHub #42), even once AppKit itself already had the main window
    /// key. Chrome draws all of it in one window, so buttons take that click while focus is in this
    /// window or its children; a click into an inactive Cra still only activates it, and one that
    /// takes focus from an extension's popup only closes the popup (GitHub #87). See FirstClick.
    var takesClickFromChildWindow: Bool {
        guard let window, let key = NSApp.keyWindow else { return false }
        return FirstClick.takes(appActive: NSApp.isActive, focusInWindow: key === window || key.parent === window,
                                closedPopup: ExtensionPopupWindow.closed(by: NSApp.currentEvent))
    }

    /// The part of the view that can be on screen: its visible rect cut to every view it sits in.
    /// Since macOS 14 a view doesn't clip what it holds unless it says so (`clipsToBounds`), and
    /// AppKit's `visibleRect`, which a tracking area `.inVisibleRect` covers, isn't cut by such a
    /// view. The sidebar's spaces sit side by side on a strip, so the next space's list and tiles lay
    /// under the page with tracking areas there, and a pointer resting on the page hovered one of
    /// its tabs and showed the tab's name (#527).
    var shownRect: NSRect {
        var r = visibleRect
        var next = superview
        while let s = next, !r.isEmpty {
            r = r.intersection(convert(s.bounds, from: s))
            next = s.superview
        }
        return r
    }

    /// Whether a pointer event's spot is on the shown part of the view (`shownRect`).
    func shows(_ event: NSEvent) -> Bool {
        event.window === window && shownRect.contains(convert(event.locationInWindow, from: nil))
    }
}
