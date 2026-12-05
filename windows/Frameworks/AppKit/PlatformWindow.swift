import CoreFoundation
import Foundation
import WinHost

/// Owns the native window for an AppKit view hierarchy. All callbacks run on
/// the thread that owns the HWND and pumps its Win32 message queue.
public final class PlatformWindow {
    public let window: NSWindow
    public private(set) var handle: UnsafeMutableRawPointer?
    private var host: OpaquePointer?
    public private(set) var scale: CGFloat = 1
    public private(set) var size: CGSize = .zero
    public var didResize: ((CGSize) -> Void)?
    public var didPaint: ((UnsafeMutableRawPointer) -> Void)?
    public var didTick: (() -> Void)?
    public var didClose: (() -> Void)?
    public var didScroll: ((NSEvent) -> Void)?
    private var pressed = false

    public init(window: NSWindow) {
        self.window = window
    }

    public func open(title: String, maximized: Bool = false) -> Bool {
        create(title: title, contentFrame: nil) { craWindowShow($0, maximized ? 1 : 0) }
    }

    func open(title: String, contentFrame: NSRect, activate: Bool) -> Bool {
        create(title: title, contentFrame: contentFrame) { craWindowOrderFront($0, activate ? 1 : 0) }
    }

    private func create(title: String, contentFrame: NSRect?, show: (OpaquePointer) -> Void) -> Bool {
        guard host == nil, window.platformHost == nil else { return false }
        window.platformHost = self
        let owner = Unmanaged.passRetained(self)
        let created = Array(title.utf16) + [0]
        host = created.withUnsafeBufferPointer { title in
            craWindowCreate(title.baseAddress, { host, event, context in
                guard let host, let event, let context else { return 0 }
                let owner = Unmanaged<PlatformWindow>.fromOpaque(context)
                let view = owner.takeUnretainedValue()
                let result = view.receive(host, event.pointee)
                if event.pointee.kind == CraClosed { owner.release() }
                return result
            }, owner.toOpaque())
        }
        guard let host else {
            window.platformHost = nil
            owner.release()
            return false
        }
        handle = craWindowHandle(host)
        window.displayHandle = handle
        if let handle {
            MainActor.assumeIsolated { NSApplication.shared.hostedWindows[handle] = window }
        }
        window.onInvalidate = { [weak self] _ in self?.invalidate() }
        if let contentFrame {
            craWindowSetContentFrame(host, CraRect(x: Double(contentFrame.origin.x), y: Double(contentFrame.origin.y),
                                                  width: Double(contentFrame.width), height: Double(contentFrame.height)))
        }
        #if os(Windows)
        MainActor.assumeIsolated { NSApplication.shared.scheduleSystemAppearanceRefresh() }
        #endif
        show(host)
        return true
    }

    public static func run() -> Int32 {
        CFRunLoopGetMain().runWindowsPump {
            craRunEventLoop({
                // limitDate services ready Foundation work and returns the next timer.
                // The bounded wait also catches a Foundation source scheduled by another thread.
                guard let date = RunLoop.main.limitDate(forMode: .default) else { return 1000 }
                let milliseconds = ceil(date.timeIntervalSinceNow * 1000)
                return UInt32(min(1000, max(0, milliseconds)))
            }, { waking in
                CFRunLoopGetMain().notify(waking == 0 ? .beforeWaiting : .afterWaiting)
            })
        }
    }

    func orderFront(activate: Bool) {
        if let host { craWindowOrderFront(host, activate ? 1 : 0) }
    }

    func hide() {
        if let host { craWindowHide(host) }
    }

    func setTitle(_ title: String) {
        guard let host else { return }
        (Array(title.utf16) + [0]).withUnsafeBufferPointer { craWindowSetTitle(host, $0.baseAddress) }
    }

    public func close() { if let host { craWindowClose(host) } }
    public func invalidate() { if let host { craWindowInvalidate(host) } }

    public func setTimer(milliseconds: UInt32) {
        guard let host else { return }
        if milliseconds == 0 { craWindowStopTimer(host) }
        else { craWindowSetTimer(host, milliseconds) }
    }

    private func receive(_ native: OpaquePointer, _ e: CraHostEvent) -> Int32 {
        let point = NSPoint(x: e.x, y: e.y)
        let modifiers: NSEvent.ModifierFlags = e.shift == 0 ? [] : [.shift]
        var cursor: NSCursor?
        switch e.kind {
        case CraApplicationActivation:
            MainActor.assumeIsolated { NSApplication.shared.checkActivationSoon() }
        case CraGeometry, CraActive:
            if e.kind == CraActive {
                MainActor.assumeIsolated {
                    let app = NSApplication.shared
                    if handle != nil, e.active != 0, window.canBecomeMain { app.lastMainWindow = window }
                    app.checkActivationSoon()
                }
            }
            scale = CGFloat(e.scale)
            let newSize = CGSize(width: e.width, height: e.height)
            let resized = newSize != size
            size = newSize
            window.updatePlatformGeometry(contentFrameInScreen: NSRect(origin: .init(x: e.screenX, y: e.screenY), size: size),
                                          backingScaleFactor: scale)
            window.updatePlatformState(isVisible: e.visible != 0, isKeyWindow: e.active != 0)
            if resized { didResize?(size) }
        #if os(Windows)
        case CraAppearanceChanged:
            MainActor.assumeIsolated { NSApplication.shared.scheduleSystemAppearanceRefresh() }
        #endif
        case CraPaint:
            guard let dc = e.dc else { break }
            window.renderLayers(in: dc, windowHeight: size.height, scale: scale) { layer in
                func pixels(_ r: CGRect) -> CraRect {
                    CraRect(x: Double(r.minX * scale), y: Double((size.height - r.maxY) * scale),
                            width: Double(r.width * scale), height: Double(r.height * scale))
                }
                func argb(_ color: NSColor?) -> UInt32 {
                    guard let color else { return 0 }
                    func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
                    return byte(color.alpha * layer.opacity) << 24 | byte(color.red) << 16 |
                        byte(color.green) << 8 | byte(color.blue)
                }
                craPaintLayer(dc, pixels(layer.rect), pixels(layer.clip), Double(layer.cornerRadius * scale),
                              argb(layer.fill), argb(layer.border), Double(layer.borderWidth * scale))
            }
            window.renderNativeControls(in: dc, windowHeight: size.height, scale: scale)
            didPaint?(dc)
        case CraPointerDown, CraPointerDouble:
            CGEventSource.recordPrimaryButtonDown()
            pressed = true
            cursor = window.dispatchPointer(.leftMouseDown, at: point, clickCount: e.kind == CraPointerDouble ? 2 : 1, modifiers: modifiers)
        case CraPointerUp:
            pressed = false
            cursor = window.dispatchPointer(.leftMouseUp, at: point, modifiers: modifiers)
        case CraPointerMove:
            cursor = window.dispatchPointer(pressed ? .leftMouseDragged : .mouseMoved, at: point, modifiers: modifiers)
        case CraPointerLeave:
            if !pressed { window.resetPointer() }
        case CraPointerCancel:
            if pressed { window.resetPointer(); pressed = false }
        case CraQueryCursor:
            cursor = window.cursor(at: point)
        case CraWheel:
            didScroll?(NSEvent(scrollAt: point, deltaX: CGFloat(e.wheelX), deltaY: CGFloat(e.wheelY), modifiers: modifiers))
        case CraTimer:
            didTick?()
        case CraCloseRequested:
            return window.shouldClose() ? 1 : 0
        case CraWillClose:
            window.notifyWillClose()
        case CraClosed:
            window.resetPointer()
            window.onInvalidate = nil
            if let handle {
                MainActor.assumeIsolated {
                    let app = NSApplication.shared
                    app.hostedWindows.removeValue(forKey: handle)
                    app.checkActivationSoon()
                }
            }
            handle = nil
            window.displayHandle = nil
            window.platformHost = nil
            window.updatePlatformState(isVisible: false, isKeyWindow: false)
            host = nil
            didClose?()
        default: break
        }
        switch cursor?.kind {
        case .resizeLeftRight: return Int32(CraHorizontalResize.rawValue)
        case .resizeUpDown: return Int32(CraVerticalResize.rawValue)
        default: return Int32(CraArrow.rawValue)
        }
    }
}
