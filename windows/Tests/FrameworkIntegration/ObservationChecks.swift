import AppKit

@MainActor @Observable
private final class ObservedSelection {
    var selected = 1
    var unrelated = 0
}

@MainActor
func checkAppKitObservation() -> Bool {
    let state = ObservedSelection()
    var changes = 0
    let selected = withObservationTracking { state.selected } onChange: {
        MainActor.assumeIsolated { changes += 1 }
    }
    state.unrelated += 1
    guard selected == 1, changes == 0 else { return false }
    state.selected = 2
    state.selected = 3
    return changes == 1
}
