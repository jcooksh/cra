import Foundation

@MainActor public protocol NSPopoverDelegate: AnyObject {
    func popoverShouldClose(_ popover: NSPopover) -> Bool
    func popoverWillShow(_ notification: Notification)
    func popoverDidShow(_ notification: Notification)
    func popoverWillClose(_ notification: Notification)
    func popoverDidClose(_ notification: Notification)
}

public extension NSPopoverDelegate {
    func popoverShouldClose(_ popover: NSPopover) -> Bool { true }
    func popoverWillShow(_ notification: Notification) {}
    func popoverDidShow(_ notification: Notification) {}
    func popoverWillClose(_ notification: Notification) {}
    func popoverDidClose(_ notification: Notification) {}
}

@MainActor public final class NSPopover: NSObject, NSWindowDelegate {
    public enum Behavior {
        case applicationDefined, transient, semitransient
    }

    nonisolated public static let willShowNotification = Notification.Name("NSPopoverWillShowNotification")
    nonisolated public static let didShowNotification = Notification.Name("NSPopoverDidShowNotification")
    nonisolated public static let willCloseNotification = Notification.Name("NSPopoverWillCloseNotification")
    nonisolated public static let didCloseNotification = Notification.Name("NSPopoverDidCloseNotification")

    public weak var delegate: (any NSPopoverDelegate)?
    public var behavior: Behavior = .applicationDefined
    public var animates = true {
        didSet { panel?.animationBehavior = animationBehavior }
    }
    public var appearance: NSAppearance? {
        didSet { panel?.appearance = appearance ?? owner?.effectiveAppearance }
    }
    public var contentViewController: NSViewController? {
        didSet {
            panel?.contentViewController = contentViewController
            reposition()
        }
    }
    public var contentSize: NSSize = .zero {
        didSet { reposition() }
    }
    public var positioningRect: NSRect = .zero {
        didSet { reposition() }
    }

    public var isShown: Bool { panel?.isVisible == true && !closing }

    /// Reports the native popover panel to window-routing code.
    public static func isPresenting(in window: NSWindow) -> Bool {
        (window as? PopoverPanel)?.presentation?.isShown == true
    }
    private var panel: PopoverPanel?
    private weak var anchor: NSView?
    private weak var owner: NSWindow?
    private var edge: NSRectEdge = .minY
    private var closing = false
    private var followAnchor: DispatchSourceTimer?
    private var pointerMonitor: Any?
    private var appObserver: NSObjectProtocol?

    private var animationBehavior: NSWindow.AnimationBehavior {
        animates && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .default : .none
    }

    public func show(relativeTo rect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        guard let controller = contentViewController,
              let window = positioningView.window, window.isVisible, !window.isMiniaturized,
              !positioningView.visibleRect.isEmpty, !closing else { return }
        if let panel {
            guard window === owner else { return }
            anchor = positioningView
            edge = preferredEdge
            positioningRect = rect
            panel.makeKey()
            return
        }

        anchor = positioningView
        owner = window
        edge = preferredEdge
        positioningRect = rect
        guard let (frame, screen) = placement() else { return }
        let panel = PopoverPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.appearance = appearance ?? window.effectiveAppearance
        panel.backgroundColor = .windowBackgroundColor
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = true
        panel.animationBehavior = animationBehavior
        panel.contentViewController = controller
        panel.delegate = self
        panel.setFrame(frame, display: false, on: screen)
        self.panel = panel
        // The owner retains the native panel, and the panel keeps even locally created popovers alive until close.
        panel.presentation = self
        send(Self.willShowNotification) { delegate?.popoverWillShow($0) }
        guard self.panel === panel, !closing else { return }
        window.addChildWindow(panel, ordered: .above)
        guard let host = panel.platformHost else {
            window.removeChildWindow(panel)
            didClose(panel)
            return
        }
        host.didClose = { [weak self, weak panel] in
            MainActor.assumeIsolated {
                if let panel { self?.didClose(panel) }
            }
        }
        installMonitors()
        panel.makeKey()
        send(Self.didShowNotification) { delegate?.popoverDidShow($0) }
    }

    public func performClose(_ sender: Any?) {
        guard panel != nil, !closing, delegate?.popoverShouldClose(self) != false else { return }
        close()
    }

    public func close() {
        guard let panel, !closing else { return }
        beginClose()
        if panel.platformHost != nil { panel.close() }
        else { didClose(panel) }
    }

    public nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated { beginClose() }
    }

    public nonisolated func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, let window = NSApp.keyWindow,
                  !self.includes(window, below: panel) else { return }
            if self.behavior == .transient || (self.behavior == .semitransient && window === self.owner) {
                self.performClose(nil)
            }
        }
    }

    private func beginClose() {
        guard !closing else { return }
        closing = true
        removeMonitors()
        send(Self.willCloseNotification) { delegate?.popoverWillClose($0) }
    }

    private func didClose(_ panel: PopoverPanel) {
        guard self.panel === panel else { return }
        beginClose()
        let returnFocus = NSApp.keyWindow == nil || NSApp.keyWindow === panel
        let previousOwner = owner
        panel.contentViewController = nil
        panel.delegate = nil
        panel.presentation = nil
        self.panel = nil
        anchor = nil
        owner = nil
        closing = false
        if returnFocus, NSApp.isActive, let previousOwner, previousOwner.isVisible, !previousOwner.isMiniaturized {
            previousOwner.makeKey()
        }
        send(Self.didCloseNotification) { delegate?.popoverDidClose($0) }
    }

    private func send(_ name: Notification.Name, to call: (Notification) -> Void) {
        let notification = Notification(name: name, object: self)
        call(notification)
        NotificationCenter.default.post(notification)
    }

    private func includes(_ window: NSWindow, below ancestor: NSWindow) -> Bool {
        var current: NSWindow? = window
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.modalRelationshipParent
        }
        return false
    }

    private func installMonitors() {
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, let window = event.window,
                      !self.includes(window, below: panel) else { return event }
                if self.behavior == .transient || (self.behavior == .semitransient && window === self.owner) {
                    self.performClose(nil)
                }
                return event
            }
        }
        appObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                             object: NSApp, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.behavior == .transient { self?.performClose(nil) }
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(25))
        timer.setEventHandler { [weak self] in self?.reposition() }
        followAnchor = timer
        timer.resume()
    }

    private func removeMonitors() {
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        if let appObserver { NotificationCenter.default.removeObserver(appObserver) }
        appObserver = nil
        followAnchor?.cancel()
        followAnchor = nil
    }

    private func reposition() {
        guard let panel, !closing else { return }
        guard let (frame, screen) = placement() else { close(); return }
        let bounds = panel.frame
        let threshold = 0.75 / screen.backingScaleFactor
        if abs(bounds.minX - frame.minX) > threshold || abs(bounds.minY - frame.minY) > threshold ||
            abs(bounds.width - frame.width) > threshold || abs(bounds.height - frame.height) > threshold {
            panel.setFrame(frame, display: true, on: screen)
        }
    }

    private func placement() -> (NSRect, NSScreen)? {
        guard let owner, owner.isVisible, !owner.isMiniaturized,
              let anchor, anchor.window === owner, !anchor.visibleRect.isEmpty,
              let controller = contentViewController else { return nil }
        let local = positioningRect == .zero ? anchor.bounds : positioningRect
        let target = owner.convertToScreen(anchor.convert(local, to: nil))
        guard !target.isNull, !target.isInfinite,
              let screen = NSScreen.screen(forFrame: target, preferring: owner.screen) ?? owner.screen else { return nil }
        let available = screen.visibleFrame
        let preferred = controller.preferredContentSize
        let fitting = controller.view.fittingSize
        let width = min(available.width, contentSize.width > 0 ? contentSize.width : preferred.width > 0 ? preferred.width : fitting.width)
        let height = min(available.height, contentSize.height > 0 ? contentSize.height : preferred.height > 0 ? preferred.height : fitting.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }

        let gap: CGFloat = 6
        func lowerSide(_ low: CGFloat, _ high: CGFloat, length: CGFloat, preferred: Bool) -> Bool {
            if preferred { return length <= low || low >= high }
            return length > high && low > high
        }
        var x = target.midX - width / 2
        var y = target.midY - height / 2
        switch edge {
        case .minX, .maxX:
            let left = lowerSide(target.minX - available.minX - gap, available.maxX - target.maxX - gap,
                                 length: width, preferred: edge == .minX)
            x = left ? target.minX - width - gap : target.maxX + gap
        case .minY, .maxY:
            let below = lowerSide(target.minY - available.minY - gap, available.maxY - target.maxY - gap,
                                  length: height, preferred: (edge == .minY) != anchor.isFlipped)
            y = below ? target.minY - height - gap : target.maxY + gap
        }
        x = min(max(x, available.minX), available.maxX - width)
        y = min(max(y, available.minY), available.maxY - height)
        return (NSRect(x: x, y: y, width: width, height: height), screen)
    }
}

private final class PopoverPanel: NSPanel {
    var presentation: NSPopover?
    override var canBecomeKey: Bool { true }

    @MainActor override func cancelOperation(_ sender: Any?) {
        presentation?.performClose(sender)
    }
}
