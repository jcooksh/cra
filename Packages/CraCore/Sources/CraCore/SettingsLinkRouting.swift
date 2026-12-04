import Foundation

extension AppSettings {
    /// Where a link from another app opens: the first matching route, else the default.
    public func destination(forExternalURL url: String) -> LinkDestination {
        linkRoutes.first { $0.matches(url) }?.destination ?? defaultLinkDestination
    }

    /// The space a URL typed in the ⌘T bar opens in (#421): Arc 1.173 runs it through the routes
    /// too, and when the first match is a route to a space the new tab opens there and the window
    /// switches to it. Nil keeps it in the space in use: no match (the default never applies, a
    /// typed URL that matches nothing stays put in Arc), Most Recent Space (the window's own) and
    /// a Little Window (not seen in Arc for typed URLs).
    public func space(forTypedURL url: String) -> UUID? {
        guard case .space(let id)? = linkRoutes.first(where: { $0.matches(url) })?.destination else { return nil }
        return id
    }
}

extension AppSettings {
    /// The space an in-app link click should open in (#868), or `nil` to stay in `currentSpaceID`.
    public func space(forLinkURL url: String,
                      currentSpaceID: UUID?,
                      isStandalone: Bool,
                      spaceAvailable: (UUID) -> Bool) -> UUID? {
        LinkRedirectRouting.targetSpace(for: url,
                                        currentSpaceID: currentSpaceID,
                                        isStandalone: isStandalone,
                                        routes: linkRoutes,
                                        spaceAvailable: spaceAvailable)
    }
}
