import CoreFoundation
import Foundation
import WinHost
import WinSDK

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
    private var pressedSecondary: Set<Int> = []
    private var applicationMenu: WindowsApplicationMenu?
    @MainActor private lazy var accessibility = WindowsAccessibility(window: window)
    @MainActor private lazy var dropDestination = WindowsDropDestination(window: window)
    private struct WindowMask {
        let path: CGPath
        let frame: NSRect
        let bounds: NSRect
        let scale: CGFloat
        let rule: CGPathFillRule
    }
    private var windowMask: WindowMask?
    private var softwareShadow: WindowsWindowShadow?

    public init(window: NSWindow) {
        self.window = window
    }

    public func open(title: String, maximized: Bool = false) -> Bool {
        create(title: title, contentFrame: nil) {
            if window.parent == nil { craWindowShow($0, maximized ? 1 : 0) }
            else { craWindowOrderFront($0, 1) }
        }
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
                let result = MainActor.assumeIsolated { view.receive(host, event.pointee) }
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
        applyOpacity(window.alphaValue)
        window.displayHandle = handle
        if let handle {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.rememberWindow(window)
                app.hostedWindows[handle] = window
                app.hostedWindowSetChanged()
                accessibility.install(on: handle)
                dropDestination.install(on: handle)
                if let panel = window as? NSPanel { configure(panel: panel) }
                updateCollectionBehavior()
                updateLevel()
                updateCaption()
                updateDarkMode()
                updateBackgroundDragging()
                updateAnimationBehavior()
                updateShadow()
                updateMinimumSize()
                _ = setAccessory(app.activationPolicy() == .accessory)
                setApplicationHidden(app.isHidden)
                updateWindowActivation(app.isActive)
                setApplicationMenu(app.mainMenu)
                app.refreshWindowModality()
            }
        }
        window.onInvalidate = { [weak self] rect in self?.invalidate(rect) }
        if let contentFrame {
            #if os(Windows)
            MainActor.assumeIsolated {
                window.setFrame(contentFrame, display: false, on: window.savedPlacementScreen)
                window.savedPlacementScreen = nil
            }
            #else
            craWindowSetContentFrame(host, CraRect(x: Double(contentFrame.origin.x), y: Double(contentFrame.origin.y),
                                                  width: Double(contentFrame.width), height: Double(contentFrame.height)))
            #endif
        }
        #if os(Windows)
        MainActor.assumeIsolated { NSApplication.shared.scheduleSystemAppearanceRefresh() }
        #endif
        window.platformWindowReadyForAttachments()
        show(host)
        return true
    }

    private static let foundationDeadline: CraRunLoopDeadline = {
        // limitDate services ready Foundation work and returns the next timer.
        // The bounded wait also catches a Foundation source scheduled by another thread.
        guard let date = RunLoop.main.limitDate(forMode: .default) else { return 1000 }
        let milliseconds = ceil(date.timeIntervalSinceNow * 1000)
        return UInt32(min(1000, max(0, milliseconds)))
    }

    private static let observeWait: CraRunLoopWaitObserver = { waking in
        CFRunLoopGetMain().notify(waking == 0 ? .beforeWaiting : .afterWaiting)
    }

    public static func run() -> Int32 {
        CFRunLoopGetMain().runWindowsPump { craRunEventLoop(foundationDeadline, observeWait) }
    }

    static func runModal() -> Int32 {
        CFRunLoopGetMain().runWindowsPump {
            craRunModalEventLoop(foundationDeadline, observeWait) {
                MainActor.assumeIsolated {
                    guard let session = NSApplication.shared.modalSessions.last else { return 0 }
                    return session.response == nil ? 1 : 0
                }
            }
        }
    }

    func configure(panel: NSPanel) {
        guard let host else { return }
        let style = panel.styleMask
        var options: Int32 = 0
        if style.contains(.titled) { options |= CraPanelTitled.rawValue }
        if style.contains(.closable) { options |= CraPanelClosable.rawValue }
        if style.contains(.miniaturizable) { options |= CraPanelMinimizable.rawValue }
        if style.contains(.resizable) { options |= CraPanelResizable.rawValue }
        let isModal = MainActor.assumeIsolated { NSApplication.shared.modalWindow === panel }
        if !isModal, panel.sheetParent == nil, style.contains(.nonactivatingPanel) { options |= CraPanelNonactivating.rawValue }
        if panel.canBecomeKey { options |= CraPanelCanBecomeKey.rawValue }
        if panel.becomesKeyOnlyIfNeeded { options |= CraPanelOnlyKeyIfNeeded.rawValue }
        craWindowConfigurePanel(host, UInt32(options))
    }

    func updateLevel() {
        guard let host else { return }
        // Win32 exposes one always-on-top band for above-normal levels.
        craWindowSetFloatingLevel(host, window.level.rawValue > 0 ? 1 : 0)
    }

    func updateCollectionBehavior() {
        if let host { craWindowSetCollectionBehavior(host, UInt32(truncatingIfNeeded: window.collectionBehavior.rawValue)) }
    }

    func updateMinimumSize() {
        let minimum = window.minimumContentSize
        craWindowSetMinimumContentSize(host, Int32(minimum.width), Int32(minimum.height))
    }

    func updateShadow(refresh: Bool = false) {
        guard let host else { return }
        let usesNativeFrame = window.styleMask.contains(.titled) || window.styleMask.contains(.resizable)
        craWindowSetShadow(host, window.hasShadow || !usesNativeFrame ? 1 : 0)
        MainActor.assumeIsolated {
            if window.hasShadow && !usesNativeFrame {
                if softwareShadow == nil {
                    softwareShadow = WindowsWindowShadow(owner: window, margin: 20,
                                                         cornerRadius: window.contentView?.layer?.cornerRadius ?? 0,
                                                         radius: 8, drop: 4, opacity: 0.42)
                } else if refresh {
                    softwareShadow?.refresh()
                }
            } else {
                softwareShadow?.close()
                softwareShadow = nil
            }
        }
    }

    func updateCaption() {
        guard let host else { return }
        craWindowConfigureCaption(host, UInt32(window.styleMask.rawValue & 0xf),
                                  window.hiddenCaptionControls, window.disabledCaptionControls)
        var appearance: UInt32 = 0
        if window.titleVisibility == .hidden { appearance |= UInt32(CraCaptionHideTitle.rawValue) }
        if window.titlebarAppearsTransparent { appearance |= UInt32(CraCaptionTransparent.rawValue) }
        craWindowSetCaptionAppearance(host, appearance)
        MainActor.assumeIsolated { setApplicationMenu(NSApplication.shared.mainMenu) }
    }

    func updateDarkMode() {
        #if os(Windows)
        guard let host else { return }
        let dark = MainActor.assumeIsolated { window.effectiveAppearance.name == .darkAqua }
        craWindowSetDarkMode(host, dark ? 1 : 0)
        #endif
    }

    func updateAnimationBehavior() {
        if let host { craWindowSetTransitionsDisabled(host, window.animationBehavior == .none ? 1 : 0) }
    }

    func updateBackgroundDragging() {
        if let host { craWindowSetBackgroundDraggable(host, window.isMovableByWindowBackground ? 1 : 0) }
    }

    func updateWindowActivation(_ active: Bool) {
        guard let host else { return }
        craWindowSetActivationSuppressed(host, window.sheetParent == nil && window.hidesOnDeactivate && !active ? 1 : 0)
    }

    func orderFront(activate: Bool) {
        if let host { craWindowOrderFront(host, activate ? 1 : 0) }
    }

    func showAtBack(title: String, contentFrame: NSRect) {
        if let host { craWindowOrderBack(host) }
        else { _ = create(title: title, contentFrame: contentFrame) { craWindowOrderBack($0) } }
    }

    func displayPendingPaint() {
        if let hwnd = window.nativeWindowHandle { _ = UpdateWindow(hwnd.assumingMemoryBound(to: HWND__.self)) }
    }

    func applyOpacity(_ value: CGFloat) {
        if let host { craWindowSetLayeredInput(host, UInt8((value * 255).rounded()), window.ignoresMouseEvents ? 1 : 0) }
    }

    func hide() {
        if let host { craWindowHide(host) }
    }

    func setAccessory(_ accessory: Bool) -> Bool {
        guard let host else { return false }
        return craWindowSetAccessory(host, accessory ? 1 : 0) != 0
    }

    func setApplicationHidden(_ hidden: Bool) {
        if let host { craWindowSetApplicationHidden(host, hidden ? 1 : 0) }
    }

    func focusKeyboard() {
        if let host { craWindowFocus(host) }
    }

    func setTitle(_ title: String) {
        guard let host else { return }
        (Array(title.utf16) + [0]).withUnsafeBufferPointer { craWindowSetTitle(host, $0.baseAddress) }
    }

    public func close() { if let host { craWindowClose(host) } }
    func closeSynchronously() { if let host { craWindowCloseSynchronously(host) } }
    public func invalidate() {
        if let host { craWindowInvalidate(host) }
        invalidateAccessibility()
    }

    private func invalidate(_ rect: NSRect) {
        if let host, !rect.isNull, !rect.isInfinite, !rect.isEmpty {
            craWindowInvalidateRect(host, paintPixels(rect))
        }
        invalidateAccessibility()
    }

    private func paintPixels(_ rect: NSRect) -> CraRect {
        CraRect(x: Double(rect.minX * scale), y: Double((size.height - rect.maxY) * scale),
                width: Double(rect.width * scale), height: Double(rect.height * scale))
    }

    func invalidateAccessibility() {
        if let handle { craInvalidateAccessibility(handle) }
    }

    public func setTimer(milliseconds: UInt32) {
        guard let host else { return }
        if milliseconds == 0 { craWindowStopTimer(host) }
        else { craWindowSetTimer(host, milliseconds) }
    }

    private var usesNativeMenuBar: Bool {
        guard window.canBecomeMain else { return false }
        if window.titlebarAppearsTransparent && window.titleVisibility == .hidden { return false }
        if window.styleMask.contains(.fullSizeContentView) && !window.styleMask.contains(.resizable) { return false }
        return true
    }

    @MainActor
    func setApplicationMenu(_ source: NSMenu?) {
        guard let handle else { return }
        let wantsNative = usesNativeMenuBar
        let next = wantsNative ? source.flatMap { WindowsApplicationMenu($0, owner: handle.assumingMemoryBound(to: HWND__.self)) } : nil
        if source != nil, wantsNative, next == nil { return }
        if next == nil, applicationMenu == nil { return }
        if craSetApplicationWindowMenu(handle, next.map { UnsafeMutableRawPointer($0.handle) }) != 0 {
            applicationMenu = next
        }
    }

    @MainActor func performMenuEquivalent(_ event: NSEvent) -> Bool {
        guard window.canBecomeMain || applicationMenu != nil else { return false }
        return NSApplication.shared.mainMenu?.performKeyEquivalent(with: event) == true
    }

    @MainActor func performWindowMenuEquivalent(_ event: NSEvent, native: Bool) -> Bool {
        if native {
            guard !event.isARepeat else { return false }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .function])
            let characters = event.charactersIgnoringModifiers?.unicodeScalars
            let isFunctionKey = characters?.count == 1 &&
                characters?.first.map { (0xf704...0xf71b).contains($0.value) } == true
            guard !modifiers.isEmpty || isFunctionKey else { return false }
        }
        return performMenuEquivalent(event)
    }

    @MainActor func dispatchScroll(_ event: NSEvent) {
        didScroll?(event)
        window.scrollAtPointer(event)
    }

    private func updateWindowMask() {
        guard let hwnd = handle?.assumingMemoryBound(to: HWND__.self) else { return }
        // Borderless panels map their content directly onto the window region.
        // Titled and resizable windows keep their nonclient chrome.
        guard window is NSPanel, !window.styleMask.contains(.titled), !window.styleMask.contains(.resizable),
              let view = window.contentView, let shape = view.layer?.mask as? CAShapeLayer,
              let path = shape.path, !shape.isHidden, shape.opacity == 1, shape.fillColor?.alpha == 1 else {
            if windowMask != nil {
                windowMask = nil
                _ = SetWindowRgn(hwnd, nil, true)
            }
            return
        }
        if let mask = windowMask, mask.path === path, mask.frame == shape.frame, mask.bounds == view.bounds,
           mask.scale == scale, mask.rule == shape.fillRule { return }
        guard let region = NSGraphicsContext.maskRegion(shape, of: view, windowHeight: size.height, scale: scale) else { return }
        windowMask = WindowMask(path: path, frame: shape.frame, bounds: view.bounds, scale: scale, rule: shape.fillRule)
        if SetWindowRgn(hwnd, region, true) == 0 {
            windowMask = nil
            _ = DeleteObject(region)
        }
    }

    @MainActor private func receive(_ native: OpaquePointer, _ e: CraHostEvent) -> Int32 {
        let point = NSPoint(x: e.x, y: e.y)
        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(e.keyModifiers))
        var cursor: NSCursor?
        switch e.kind {
        case CraCaptionHit:
            guard window.isMovable else { return 0 }
            guard let content = window.contentView, content.frame.contains(point) else { return 1 }
            content.layoutSubtreeIfNeeded()
            guard let hit = content.hitTest(point) else { return 1 }
            return window.canMoveWindow(forHit: hit, at: point) ? 1 : 0
        case CraPanelKeyRequest:
            return MainActor.assumeIsolated { window.panelNeedsKey(at: point) ? 1 : 0 }
        case CraKeyDown, CraKeyUp, CraFlagsChanged:
            let type: NSEvent.EventType = e.kind == CraKeyDown ? .keyDown : e.kind == CraKeyUp ? .keyUp : .flagsChanged
            let event = NSEvent(type: type, window: window, at: point, clickCount: 0,
                                modifiers: modifiers, keyCode: e.keyCode,
                                characters: e.keyCharacters.map { String(decodingCString: $0, as: UTF16.self) },
                                charactersIgnoringModifiers: e.keyUnmodified.map { String(decodingCString: $0, as: UTF16.self) },
                                nativeMenuKey: UnicodeScalar(e.menuKey).flatMap { e.menuKey == 0 ? nil : String($0) },
                                isARepeat: e.keyRepeat != 0, timestamp: eventTimestamp(e))
            return window.dispatchEvent(event, nativeKey: true).handled ? 1 : 0
        case CraMenuPopup, CraMenuCommand:
            guard let menu = e.menu else { return 0 }
            let nativeMenu = menu.assumingMemoryBound(to: HMENU__.self)
            return MainActor.assumeIsolated {
                if e.kind == CraMenuPopup { return applicationMenu?.refresh(nativeMenu) == true ? 1 : 0 }
                return applicationMenu?.perform(nativeMenu, at: Int(e.menuIndex), window: window) == true ? 1 : 0
            }
        case CraApplicationActivation:
            MainActor.assumeIsolated { NSApplication.shared.checkActivationSoon() }
        case CraGeometry, CraActive:
            if e.kind == CraActive {
                MainActor.assumeIsolated {
                    let app = NSApplication.shared
                    app.checkActivationSoon()
                }
            }
            let previousScale = scale
            scale = CGFloat(e.scale)
            let fallback = NSRect(x: e.screenX, y: e.screenY, width: e.width, height: e.height)
            #if os(Windows)
            let contentFrame = window.readWindowsContentFrame() ?? (handle
                .map { IsIconic($0.assumingMemoryBound(to: HWND__.self)) } == true ? window.frame : fallback)
            #else
            let contentFrame = fallback
            #endif
            let previousFrame = window.frame
            let resized = contentFrame.size != size
            let visibilityChanged = window.isVisible != (e.visible != 0)
            let keyChanged = window.isKeyWindow != (e.active != 0)
            size = contentFrame.size
            window.updatePlatformGeometry(contentFrameInScreen: contentFrame, backingScaleFactor: scale)
            window.updatePlatformState(isVisible: e.visible != 0, isKeyWindow: e.active != 0)
            if e.kind == CraActive { window.focusInitialFirstResponder() }
            // Accessibility snapshots use client coordinates. Their screen
            // position follows the HWND without rebuilding the tree on a move.
            if resized || scale != previousScale || visibilityChanged || keyChanged || e.kind == CraActive {
                invalidateAccessibility()
            }
            if resized { didResize?(size) }
            #if os(Windows)
            // Ignore initial HWND construction and frames superseded in a callback.
            if handle != nil, window.frame == contentFrame {
                MainActor.assumeIsolated { window.notifyFrameChange(from: previousFrame) }
            }
            #endif
        #if os(Windows)
        case CraAppearanceChanged:
            MainActor.assumeIsolated { NSApplication.shared.scheduleSystemAppearanceRefresh() }
        case CraDisplayChanged:
            MainActor.assumeIsolated {
                NSScreen.displayConfigurationChanged()
                NSApplication.shared.checkWindowOcclusionSoon()
            }
        #endif
        case CraPaint:
            guard let dc = e.dc else { break }
            let client = NSRect(origin: .zero, size: size)
            let pixels = e.paintRect
            let damage = NSRect(x: pixels.x / scale, y: size.height - (pixels.y + pixels.height) / scale,
                                width: pixels.width / scale, height: pixels.height / scale).intersection(client)
            guard !damage.isEmpty else { break }
            window.prepareForPlatformPaint()
            updateWindowMask()
            func paintLayer(_ layer: NSViewLayerSnapshot) {
                let clip = layer.clip.intersection(damage)
                guard !clip.isEmpty else { return }
                func argb(_ color: NSColor?) -> UInt32 {
                    guard let color else { return 0 }
                    func byte(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
                    return byte(color.alpha * layer.opacity) << 24 | byte(color.red) << 16 |
                        byte(color.green) << 8 | byte(color.blue)
                }
                craPaintLayer(dc, paintPixels(layer.rect), paintPixels(clip), Double(layer.cornerRadius * scale),
                              argb(layer.fill), argb(layer.border), Double(layer.borderWidth * scale))
            }
            func paintBackground(_ color: NSColor) {
                paintLayer(NSViewLayerSnapshot(rect: client, clip: damage, fill: color, border: nil,
                                              borderWidth: 0, cornerRadius: 0, opacity: 1))
            }
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                let background = window.backgroundColor
                if craSetTransparentWindowBackground(native, !window.isOpaque && background.alphaComponent < 1 ? 1 : 0) != 0 {
                    craClearDesktopBackdrop(dc, paintPixels(damage))
                }
                if window.isOpaque && background.alphaComponent < 1 {
                    paintBackground(.windowBackgroundColor)
                }
                if background.alphaComponent > 0 {
                    paintBackground(background)
                }
            }
            var nativeBackdrop: Bool?
            var highContrast: Bool?
            window.renderLayers(in: dc, damage: damage, windowHeight: size.height, scale: scale, materials: { view, rect, clip, opacity in
                guard let material = view as? NSVisualEffectView else { return }
                MainActor.assumeIsolated {
                    let contrast = highContrast ?? (craSystemHighContrast() != 0)
                    highContrast = contrast
                    if material.usesDesktopBackdrop(opacity: opacity, highContrast: contrast) {
                        let available = nativeBackdrop ?? (craSetDesktopBackdrop(native, 1) != 0)
                        nativeBackdrop = available
                        if available {
                            let affected = clip.intersection(damage)
                            if !affected.isEmpty { craClearDesktopBackdrop(dc, self.paintPixels(affected)) }
                            return
                        }
                    }
                    paintLayer(NSViewLayerSnapshot(rect: rect, clip: clip, fill: material.materialColor(highContrast: contrast),
                                                   border: nil, borderWidth: 0, cornerRadius: material.layer?.cornerRadius ?? 0,
                                                   opacity: opacity))
                }
            }, paintLayer)
            if nativeBackdrop != true { _ = craSetDesktopBackdrop(native, 0) }
            window.renderNativeControls(in: dc, damage: damage, windowHeight: size.height, scale: scale)
            didPaint?(dc)
            craWindowPaintClientCaption(native, dc, window.effectiveAppearance.name == .darkAqua ? 1 : 0)
        case CraPointerDown, CraPointerDouble:
            let button = Int(e.pointerButton)
            let type: NSEvent.EventType
            if button == 0 {
                CGEventSource.recordPrimaryButtonDown()
                pressed = true
                type = .leftMouseDown
            } else {
                pressedSecondary.insert(button)
                type = button == 1 ? .rightMouseDown : .otherMouseDown
            }
            cursor = window.dispatchPointer(type, at: point, clickCount: e.kind == CraPointerDouble ? 2 : 1,
                                            modifiers: modifiers, timestamp: eventTimestamp(e), buttonNumber: button)
        case CraPointerUp:
            let button = Int(e.pointerButton)
            let type: NSEvent.EventType
            if button == 0 {
                pressed = false
                type = .leftMouseUp
            } else {
                pressedSecondary.remove(button)
                type = button == 1 ? .rightMouseUp : .otherMouseUp
            }
            cursor = window.dispatchPointer(type, at: point, modifiers: modifiers,
                                            timestamp: eventTimestamp(e), buttonNumber: button)
        case CraPointerMove:
            let button = Int(e.pointerButton)
            let type: NSEvent.EventType
            if pressed { type = .leftMouseDragged }
            else if pressedSecondary.contains(button) { type = button == 1 ? .rightMouseDragged : .otherMouseDragged }
            else { type = .mouseMoved }
            cursor = window.dispatchPointer(type, at: point, modifiers: modifiers,
                                            timestamp: eventTimestamp(e), buttonNumber: type == .mouseMoved || pressed ? 0 : button)
        case CraPointerLeave:
            pressedSecondary.removeAll()
            if !pressed {
                _ = window.dispatchPointer(.mouseExited, at: point, modifiers: modifiers, timestamp: eventTimestamp(e))
            }
        case CraPointerCancel:
            pressedSecondary.removeAll()
            if pressed { window.resetPointer(); pressed = false }
            else { window.cancelSecondaryPointer() }
        case CraQueryCursor:
            cursor = window.cursor(at: point)
        case CraWheel:
            let horizontalShift = modifiers.contains(.shift) && e.wheelX == 0
            let incoming = NSEvent(type: .scrollWheel, window: window, at: point,
                                   delta: .init(x: horizontalShift ? e.wheelY : -e.wheelX,
                                                y: horizontalShift ? 0 : e.wheelY), clickCount: 0,
                                   modifiers: modifiers, timestamp: eventTimestamp(e))
            _ = window.dispatchEvent(incoming)
        case CraTimer:
            didTick?()
        case CraCloseRequested:
            return window.shouldClose() ? 1 : 0
        case CraWillClose:
            window.notifyWillClose()
        case CraClosed:
            softwareShadow?.close()
            softwareShadow = nil
            window.platformWindowClosed()
            MainActor.assumeIsolated {
                applicationMenu?.attachedWindowClosing()
                applicationMenu = nil
            }
            window.resetPointer()
            window.onInvalidate = nil
            if let handle {
                MainActor.assumeIsolated {
                    let app = NSApplication.shared
                    app.hostedWindows.removeValue(forKey: handle)
                    app.hostedWindowSetChanged()
                    app.checkActivationSoon()
                }
            }
            handle = nil
            windowMask = nil
            window.displayHandle = nil
            window.platformHost = nil
            window.updatePlatformState(isVisible: false, isKeyWindow: false)
            host = nil
            MainActor.assumeIsolated { window.updateOcclusionState(visible: false) }
            didClose?()
        default: break
        }
        if let cursor {
            cursor.set()
            return Int32(CraCursorApplied.rawValue)
        }
        return Int32(CraArrow.rawValue)
    }
    private func eventTimestamp(_ event: CraHostEvent) -> TimeInterval {
        max(0, ProcessInfo.processInfo.systemUptime - event.eventAge)
    }

}
