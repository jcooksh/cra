import Foundation

extension SidebarChildOrder {
    /// The insertion index was measured before detaching the same parent's child.
    public static func insertDetached(_ id: UUID, into children: inout [UUID], at index: Int?, previousIndex: Int?) {
        var at = index ?? children.count
        if let previousIndex, previousIndex < at { at -= 1 }
        children.insert(id, at: min(max(0, at), children.count))
    }

    /// A Favorites slot counts the visible resting tiles, while the store owns all children.
    public static func favoriteInsertionIndex(for id: UUID, slot: Int, visible: [UUID], children: [UUID]) -> Int {
        let resting = visible.filter { $0 != id }
        guard resting.indices.contains(slot) else { return children.count }
        return children.firstIndex(of: resting[slot]) ?? children.count
    }
}

extension SidebarRowPress {
    public static func becomesDrag(from down: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - down.x, point.y - down.y) > 3
    }
}
