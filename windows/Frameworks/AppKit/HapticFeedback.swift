import Foundation
import WinHost

@MainActor
public final class NSHapticFeedbackManager {
    public enum FeedbackPattern { case generic, alignment, levelChange }
    public enum PerformanceTime { case `default`, now, drawCompleted }

    public static let defaultPerformer = NSHapticFeedbackManager()
    private init() {}

    public var isAvailable: Bool { craInputHapticsStatus() > 0 }

    public func perform(_ pattern: FeedbackPattern, performanceTime: PerformanceTime) {
        let native: CraHapticPattern = switch pattern {
        case .generic: CraHapticGeneric
        case .alignment: CraHapticAlignment
        case .levelChange: CraHapticLevelChange
        }
        if performanceTime == .drawCompleted {
            let window = NSApplication.shared.keyWindow
            DispatchQueue.main.async {
                guard let window, NSApplication.shared.keyWindow === window else { return }
                window.platformHost?.displayPendingPaint()
                _ = craPerformInputHaptic(native)
            }
        } else {
            _ = craPerformInputHaptic(native)
        }
    }
}
