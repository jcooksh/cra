#if os(Windows)
import Foundation
import WinHost

open class NSVisualEffectView: NSView {
    public enum Material: Int {
        case appearanceBased = 0, light, dark, titlebar, selection, menu, popover, sidebar, mediumLight, ultraDark
        case headerView, sheet, windowBackground, hudWindow
        case fullScreenUI = 15, toolTip = 17, contentBackground
        case underWindowBackground = 21, underPageBackground
    }

    public enum BlendingMode: Int { case behindWindow, withinWindow }
    public enum State: Int { case followsWindowActiveState, active, inactive }

    public var material: Material = .appearanceBased { didSet { setNeedsDisplay(bounds) } }
    public var blendingMode: BlendingMode = .behindWindow { didSet { setNeedsDisplay(bounds) } }
    public var state: State = .followsWindowActiveState { didSet { setNeedsDisplay(bounds) } }
    public var maskImage: NSImage? { didSet { setNeedsDisplay(bounds) } }

    /// Leaves the material in the view hierarchy while using an opaque surface.
    public var allowsDesktopBackdrop = true { didSet { setNeedsDisplay(bounds) } }

    // AppSupport supplies UISettings.AdvancedEffectsEnabled for the process.
    // Keep the opaque fallback until that setting can be confirmed.
    @MainActor public static var systemAllowsDesktopBackdrop = false {
        didSet {
            guard oldValue != systemAllowsDesktopBackdrop else { return }
            for window in NSApplication.shared.hostedWindows.values {
                window.invalidateContents(NSRect(origin: .zero, size: window.frame.size))
            }
        }
    }

    private var drawsActiveMaterial: Bool {
        switch state {
        case .followsWindowActiveState: window?.isKeyWindow == true
        case .active: true
        case .inactive: false
        }
    }

    @MainActor func usesDesktopBackdrop(opacity: CGFloat, highContrast: Bool) -> Bool {
        Self.systemAllowsDesktopBackdrop && allowsDesktopBackdrop && !highContrast &&
            blendingMode == .behindWindow && drawsActiveMaterial && opacity == 1 &&
            (layer?.cornerRadius ?? 0) == 0
    }

    @MainActor func materialColor(highContrast: Bool) -> NSColor {
        if highContrast { return .windowBackgroundColor }
        let dark: Bool
        switch material {
        case .dark, .ultraDark: dark = true
        case .light, .mediumLight: dark = false
        default: dark = effectiveAppearance.name == .darkAqua
        }
        let white: CGFloat = dark ? (drawsActiveMaterial ? 0.16 : 0.20) : (drawsActiveMaterial ? 0.94 : 0.97)
        return NSColor(white: white, alpha: 1)
    }
}
#endif
