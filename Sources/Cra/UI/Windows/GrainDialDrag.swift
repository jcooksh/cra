import SwiftUI

/// The grain knob maps the pointer's angle from twelve o'clock to the control value.
func grainDialDragGesture(center: CGPoint, update: @escaping @MainActor (Double) -> Void) -> some Gesture {
    DragGesture(minimumDistance: 0).onChanged { gesture in
        var angle = atan2(gesture.location.y - center.y, gesture.location.x - center.x) + .pi / 2
        if angle < 0 { angle += 2 * .pi }
        MainActor.assumeIsolated { update(angle / (2 * .pi)) }
    }
}
