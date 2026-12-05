import AppKit
import Foundation
import UWP

@MainActor
func checkDisplayAccessibility() -> [(Bool, String)] {
    let original = ReduceTransparency.shared
    original.start()
    let reduced = !UISettings().advancedEffectsEnabled
    let supported = WindowsDisplayAccessibility.shared.isObserving
    let matches = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency == reduced && original.isOn == reduced

    let values = DisplayTestValues()
    let notifications = NotificationCenter.default.addObserver(forName: ReduceTransparency.changed, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { values.changes.append(ReduceTransparency.shared.isOn) }
    }
    defer { NotificationCenter.default.removeObserver(notifications) }
    original.force(!reduced)
    original.force(!reduced)
    original.force(nil)

    return [
        (supported, "swift-winrt subscribed to the native UISettings transparency event"),
        (matches, "original ReduceTransparency reads the projected Windows UISettings value"),
        (NSVisualEffectView.systemAllowsDesktopBackdrop == !reduced,
         "AppKit material backdrop follows native UISettings independently of Cra's local override"),
        (values.changes == [!reduced, reduced] && original.isOn == reduced,
         "original override and reset notify once per change after updating state")
    ]
}

@MainActor private final class DisplayTestValues {
    var changes: [Bool] = []
}
