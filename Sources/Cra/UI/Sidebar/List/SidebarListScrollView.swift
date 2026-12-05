import AppKit
import CraCore

/// The scroll view of every list in the sidebar: a space's tabs and the Library's pages. Space
/// and Library swipes are read by the window controller's scroll monitor, which has to see every
/// event of a gesture: responsive scrolling takes a gesture's events off that path once it starts
/// over the list, and the swipe then never arrives, or loses its end and stays between two pages
/// (over Library ▸ Downloads, 9 Nov 2026). A horizontal gesture never scrolls a list.
/// It goes on up instead: on the Library's Spaces page the cards scroll sideways under the
/// fingers, or under Shift and a mouse wheel, over a card's list too (Arc 1.171). A whole gesture
/// goes one way (ScrollGestureAxis): decided event by event, a sideways swipe's events that moved
/// more down than across stayed with the list, and the cards jerked (#1022).
final class SidebarListScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    private var axis = ScrollGestureAxis()
    /// For cra://debug?spacesStripSwipe: the events lists kept and sent on since the last reset.
    static var debugRoutes = (own: 0, up: 0)

    @MainActor override func scrollWheel(with event: NSEvent) {
        let route = axis.route(phase: .init(event.phase), momentum: .init(event.momentumPhase),
                               dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
        if route == .up {
            Self.debugRoutes.up += 1
            nextResponder?.scrollWheel(with: event)
            return
        }
        Self.debugRoutes.own += 1
        super.scrollWheel(with: event)
    }
}

extension ScrollGestureAxis.Phase {
    init(_ phase: NSEvent.Phase) {
        if phase.contains(.began) { self = .began }
        else if phase.contains(.changed) { self = .changed }
        else if phase.contains(.ended) { self = .ended }
        else if phase.contains(.cancelled) { self = .cancelled }
        else if phase.contains(.stationary) { self = .stationary }
        else if phase.contains(.mayBegin) { self = .mayBegin }
        else { self = .none }
    }
}

/// The cards' row. Like the tab lists (SidebarListScrollView) it stays off responsive scrolling,
/// which would take a gesture's events past the window's scroll monitor once it starts here:
/// a swipe that starts with the cards at their end has to reach the monitor to leave the Library.
final class SpacesStripScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
}
