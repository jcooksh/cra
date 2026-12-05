import AppKit
import CraCore

/// Moves the Find panel at the same speed as the floating toolbar.
enum FindPanelMotion {
    @MainActor static func move(_ panel: NSWindow, to frame: NSRect, revealingToolbar: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = revealingToolbar ? ToolbarAutoHide.revealDuration : ToolbarAutoHide.hideDuration
            context.timingFunction = CAMediaTimingFunction(name: revealingToolbar ? .easeOut : .easeIn)
            panel.animator().setFrame(frame, display: true)
        }
    }
}
