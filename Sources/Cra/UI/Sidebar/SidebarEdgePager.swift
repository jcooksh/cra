import AppKit
import CraCore
#if os(Windows)
import WinSDK
#endif

/// While a row is dragged, holding it at the sidebar's left or right edge pages to the space on
/// that side, once every SidebarEdgeDrag.delay it stays there (Arc's TablistEdgeDragController,
/// #499). It goes by the pointer, wherever it is: over the list, the page beside it or past the
/// window's edge.
@MainActor
final class SidebarEdgePager {
    weak var anchor: NSView?
    /// Called with the direction to page in.
    var onPage: (SidebarEdgeDrag.Direction) -> Void = { _ in }
    /// `cra://debug?edgeDrag`: a pointer in window coordinates in place of the real one.
    var testPoint: CGPoint?
    #if os(Windows)
    private static var ticks: [UINT_PTR: @MainActor () -> Void] = [:]
    private var timer: UINT_PTR?
    #else
    private var timer: Timer?
    #endif
    private var state = SidebarEdgeDrag()

    func start() {
        guard timer == nil else { return }
        state = SidebarEdgeDrag()
        #if os(Windows)
        // OLE's nested DoDragDrop loop dispatches Win32 timers while a pointer rests.
        let id = SetTimer(nil, 0, 33) { _, _, id, _ in
            MainActor.assumeIsolated { SidebarEdgePager.ticks[id]?() }
        }
        guard id != 0 else { return }
        Self.ticks[id] = { [weak self] in self?.tick() }
        timer = id
        #else
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // A drag keeps the run loop in event-tracking mode.
        RunLoop.main.add(t, forMode: .common)
        timer = t
        #endif
    }

    #if os(Windows)
    deinit {
        guard let timer else { return }
        DispatchQueue.main.async {
            Self.ticks.removeValue(forKey: timer)
            _ = KillTimer(nil, timer)
        }
    }
    #endif

    func stop() {
        #if os(Windows)
        if let timer {
            Self.ticks.removeValue(forKey: timer)
            _ = KillTimer(nil, timer)
        }
        #else
        timer?.invalidate()
        #endif
        timer = nil
        testPoint = nil
    }

    /// The frame the spaces page in, in window coordinates.
    var pagerFrame: CGRect? {
        guard let anchor, anchor.window != nil, !anchor.isHiddenOrHasHiddenAncestor else { return nil }
        return anchor.convert(anchor.bounds, to: nil)
    }

    private func tick() {
        guard testPoint != nil || NSEvent.pressedMouseButtons != 0 else { stop(); return }
        let point = testPoint ?? anchor?.window?.mouseLocationOutsideOfEventStream
        let edge = point.flatMap { p in pagerFrame.flatMap { SidebarEdgeDrag.direction(at: p, sidebar: $0) } }
        if let d = state.update(edge, at: CACurrentMediaTime()) { onPage(d) }
    }
}
