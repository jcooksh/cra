import SwiftUI

/// Where no control takes the press, a drag moves the Boost editor from its header or background.
func boostPanelDragGesture(_ update: @escaping @MainActor ((from: CGPoint, to: CGPoint)?) -> Void) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
        .onChanged { drag in MainActor.assumeIsolated { update((drag.startLocation, drag.location)) } }
        .onEnded { _ in MainActor.assumeIsolated { update(nil) } }
}

struct BoostPanelDrag {
    /// Where the pointer and the panel started, both in screen coordinates.
    private var initial: (pointer: CGPoint, origin: CGPoint)?

    mutating func origin(for drag: (from: CGPoint, to: CGPoint)?, panel: CGRect) -> CGPoint? {
        guard let drag else { initial = nil; return nil }
        func onScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: panel.minX + p.x, y: panel.maxY - p.y) }
        // The gesture supplies positions in the panel's coordinate space. Its current frame
        // converts those positions to screen coordinates as the panel follows the pointer.
        let pointer = onScreen(drag.to)
        let start = initial ?? (onScreen(drag.from), panel.origin)
        initial = start
        return CGPoint(x: start.origin.x + pointer.x - start.pointer.x, y: start.origin.y + pointer.y - start.pointer.y)
    }
}
