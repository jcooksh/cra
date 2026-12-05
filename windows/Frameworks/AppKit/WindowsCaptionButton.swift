import Foundation
import WinHost
#if os(Windows)
import WinSDK

public extension NSWindow {
    var isMiniaturized: Bool {
        nativeWindowHandle.map { IsIconic($0.assumingMemoryBound(to: HWND__.self)) } ?? false
    }

    var isZoomed: Bool {
        nativeWindowHandle.map { IsZoomed($0.assumingMemoryBound(to: HWND__.self)) } ?? false
    }
}
#endif

/// AppKit exposes a view for each caption button. This button forwards to its
/// HWND's nonclient control and does not participate in the client view tree.
final class WindowsCaptionButton: NSButton {
    private let type: NSWindow.ButtonType
    private var reportedUnsupportedLayout = false

    init(window: NSWindow, type: NSWindow.ButtonType) {
        self.type = type
        super.init(frame: .zero)
        attach(to: window)
        refreshFrame()
    }

    required init?(coder: NSCoder) { return nil }

    private var mask: UInt32 { 1 << type.rawValue }

    private var nativeInfo: CraCaptionControlInfo? {
        guard let handle = window?.nativeWindowHandle else { return nil }
        var info = CraCaptionControlInfo()
        return craWindowCaptionControl(handle, type.rawValue, &info) != 0 ? info : nil
    }

    override var isHidden: Bool {
        get {
            guard let window, window.styleMask.contains(.titled), window.supportsCaptionAction(type) else { return true }
            if let nativeInfo { return nativeInfo.visible == 0 }
            return window.hiddenCaptionControls & mask != 0
        }
        set {
            guard let window else { return }
            if newValue { window.hiddenCaptionControls |= mask }
            else { window.hiddenCaptionControls &= ~mask }
            window.platformHost?.updateCaption()
            refreshFrame()
        }
    }

    override var isEnabled: Bool {
        get {
            guard let window, window.supportsCaptionAction(type), window.disabledCaptionControls & mask == 0 else { return false }
            return nativeInfo.map { $0.enabled != 0 } ?? true
        }
        set {
            guard let window else { return }
            if newValue { window.disabledCaptionControls &= ~mask }
            else { window.disabledCaptionControls |= mask }
            window.platformHost?.updateCaption()
        }
    }

    override var frame: NSRect {
        get {
            guard let info = nativeInfo else { return .zero }
            let rect = info.frame
            return NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        }
        set { if newValue != frame { reportUnsupportedLayout() } }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        if newOrigin != frame.origin { reportUnsupportedLayout() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { reportUnsupportedLayout() }
    }

    func refreshFrame() {
        let physicalFrame = frame
        super.setFrameOrigin(physicalFrame.origin)
        super.setFrameSize(physicalFrame.size)
    }

    override func performClick(_ sender: Any?) {
        guard let window, isEnabled, !isHidden else { return }
        switch type {
        case .closeButton: window.performClose(sender)
        case .miniaturizeButton: window.performMiniaturize(sender)
        case .zoomButton: window.performZoom(sender)
        }
    }

    func reportUnsupportedLayout() {
        guard !reportedUnsupportedLayout else { return }
        reportedUnsupportedLayout = true
        NSLog("Cra: Windows manages the native caption button's position.")
    }
}
