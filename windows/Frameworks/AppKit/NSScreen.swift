#if os(Windows)
import Foundation
import WinHost
import WinSDK

public struct NSDeviceDescriptionKey: RawRepresentable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.init(rawValue: rawValue) }
}

public extension NSApplication {
    static let didChangeScreenParametersNotification = Notification.Name("NSApplicationDidChangeScreenParametersNotification")
}

public final class NSScreen: NSObject {
    public let frame: NSRect
    public let visibleFrame: NSRect
    public let localizedName: String
    public let backingScaleFactor: CGFloat
    public let maximumFramesPerSecond: Int
    public let isBuiltIn: Bool
    public let isPrimary: Bool

    public var maximumRefreshInterval: TimeInterval {
        maximumFramesPerSecond > 0 ? 1 / Double(maximumFramesPerSecond) : 0
    }

    public var deviceDescription: [NSDeviceDescriptionKey: Any] {
        [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: number)]
    }

    private let number: UInt32
    private let monitor: Monitor

    private init(monitor: Monitor, origin: NSPoint, number: UInt32) {
        self.monitor = monitor
        self.number = number
        localizedName = monitor.name
        backingScaleFactor = monitor.scale
        maximumFramesPerSecond = monitor.frequency
        isBuiltIn = monitor.builtIn
        isPrimary = monitor.primary
        frame = NSRect(origin: origin, size: .init(width: monitor.frame.width / monitor.scale,
                                                   height: monitor.frame.height / monitor.scale))
        let work = monitor.frame.intersection(monitor.workArea)
        let visible = work.isNull ? monitor.frame : work
        visibleFrame = NSRect(x: origin.x + (visible.minX - monitor.frame.minX) / monitor.scale,
                              y: origin.y + (visible.minY - monitor.frame.minY) / monitor.scale,
                              width: visible.width / monitor.scale, height: visible.height / monitor.scale)
    }

    public override func isEqual(_ object: Any?) -> Bool { (object as? NSScreen)?.number == number }
    public override var hash: Int { Int(number) }

    @MainActor private static var snapshots: [NSScreen] = []
    @MainActor private static var ids: [String: UInt32] = [:]
    @MainActor private static var nextScan: TimeInterval = 0
    @MainActor private static var displayChangePending = false

    @MainActor public static var screens: [NSScreen] {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextScan {
            reload()
            nextScan = now + 2
        }
        return snapshots
    }

    /// The active window's monitor for this UI thread, or the primary display.
    @MainActor public static var main: NSScreen? {
        GetActiveWindow().flatMap { screen(for: $0) } ?? screens.first
    }

    @MainActor static func displayConfigurationChanged() {
        nextScan = 0
        guard !displayChangePending else { return }
        displayChangePending = true
        let previous = snapshots
        DispatchQueue.main.async {
            displayChangePending = false
            let updated = screens
            let changed = previous.count != updated.count || !zip(previous, updated).allSatisfy { before, after in
                before == after && before.frame == after.frame && before.visibleFrame == after.visibleFrame
                    && before.backingScaleFactor == after.backingScaleFactor
                    && before.maximumFramesPerSecond == after.maximumFramesPerSecond && before.isPrimary == after.isPrimary
            }
            if changed { NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp) }
        }
    }

    @MainActor static func screen(for window: HWND) -> NSScreen? {
        guard let monitor = MonitorFromWindow(window, DWORD(MONITOR_DEFAULTTONEAREST)) else { return nil }
        return screen(forMonitor: UnsafeMutableRawPointer(monitor))
    }

    @MainActor static func screen(atNative point: POINT) -> NSScreen? {
        guard let monitor = MonitorFromPoint(point, DWORD(MONITOR_DEFAULTTONEAREST)) else { return nil }
        return screen(forMonitor: UnsafeMutableRawPointer(monitor))
    }

    @MainActor private static func screen(forMonitor handle: UnsafeMutableRawPointer) -> NSScreen? {
        if let cached = screens.first(where: { $0.monitor.handle == handle }) { return cached }
        // A window can move to a newly attached monitor before WM_DISPLAYCHANGE.
        nextScan = 0
        return screens.first { $0.monitor.handle == handle }
    }

    @MainActor static func screen(forFrame frame: NSRect, preferring previous: NSScreen? = nil) -> NSScreen? {
        if let previous, previous.frame.contains(frame) { return previous }
        let centre = NSPoint(x: frame.midX, y: frame.midY)
        let candidates = screens
        let best = candidates.max {
            let a = $0.frame.intersection(frame), b = $1.frame.intersection(frame)
            let areaA = a.isNull ? 0 : a.width * a.height
            let areaB = b.isNull ? 0 : b.width * b.height
            if areaA != areaB { return areaA < areaB }
            return distance(from: centre, to: $0.frame) > distance(from: centre, to: $1.frame)
        }
        return best
    }

    func logicalPoint(fromNative point: POINT, scale: CGFloat? = nil) -> NSPoint {
        let scale = scale ?? backingScaleFactor
        return NSPoint(x: frame.minX + (CGFloat(point.x) - monitor.frame.minX) / scale,
                       y: frame.minY + (-CGFloat(point.y) - monitor.frame.minY) / scale)
    }

    func nativePoint(fromLogical point: NSPoint) -> NSPoint {
        NSPoint(x: monitor.frame.minX + (point.x - frame.minX) * backingScaleFactor,
                y: -monitor.frame.minY - (point.y - frame.minY) * backingScaleFactor)
    }

    @MainActor private static func reload() {
        let collector = Collector()
        craVisitScreens({ context, info in
            guard let context, let info, let monitor = Monitor(info.pointee) else { return }
            Unmanaged<Collector>.fromOpaque(context).takeUnretainedValue().monitors.append(monitor)
        }, Unmanaged.passUnretained(collector).toOpaque())
        var remaining = collector.monitors.sorted {
            if $0.primary != $1.primary { return $0.primary }
            return $0.device < $1.device
        }
        guard !remaining.isEmpty else {
            snapshots = []
            return
        }
        let primary = remaining.removeFirst()
        var positioned = [makeScreen(primary, origin: .zero)]
        // Use the nearest already placed monitor as the anchor. A shared edge
        // stays shared in points even when the two displays have different DPI.
        while !remaining.isEmpty {
            var closest = (candidate: 0, anchor: 0, distance: CGFloat.infinity)
            for (candidate, monitor) in remaining.enumerated() {
                for (anchor, screen) in positioned.enumerated() {
                    let gap = distance(from: monitor.frame, to: screen.monitor.frame)
                    if gap < closest.distance { closest = (candidate, anchor, gap) }
                }
            }
            let monitor = remaining.remove(at: closest.candidate)
            let anchor = positioned[closest.anchor]
            positioned.append(makeScreen(monitor, origin: NSPoint(
                x: logicalOrigin(start: monitor.frame.minX, end: monitor.frame.maxX,
                                 anchorStart: anchor.monitor.frame.minX, anchorEnd: anchor.monitor.frame.maxX,
                                 anchorOrigin: anchor.frame.minX, scale: monitor.scale, anchorScale: anchor.backingScaleFactor),
                y: logicalOrigin(start: monitor.frame.minY, end: monitor.frame.maxY,
                                 anchorStart: anchor.monitor.frame.minY, anchorEnd: anchor.monitor.frame.maxY,
                                 anchorOrigin: anchor.frame.minY, scale: monitor.scale, anchorScale: anchor.backingScaleFactor,
                                 alignEnd: true))))
        }
        snapshots = positioned
    }

    @MainActor private static func makeScreen(_ monitor: Monitor, origin: NSPoint) -> NSScreen {
        if let number = ids[monitor.identity] { return NSScreen(monitor: monitor, origin: origin, number: number) }
        let number = UInt32(ids.count + 1)
        ids[monitor.identity] = number
        return NSScreen(monitor: monitor, origin: origin, number: number)
    }

    private static func logicalOrigin(start: CGFloat, end: CGFloat, anchorStart: CGFloat, anchorEnd: CGFloat,
                                      anchorOrigin: CGFloat, scale: CGFloat, anchorScale: CGFloat,
                                      alignEnd: Bool = false) -> CGFloat {
        // Windows aligns monitor positions from their top-left corners. In
        // AppKit coordinates that means aligning the upper y edge on overlap.
        if end <= anchorStart || (alignEnd && start < anchorEnd) {
            return anchorOrigin + (end - anchorStart) / anchorScale - (end - start) / scale
        }
        return anchorOrigin + (start - anchorStart) / anchorScale
    }

    private static func distance(from point: NSPoint, to frame: NSRect) -> CGFloat {
        let dx = max(0, frame.minX - point.x, point.x - frame.maxX)
        let dy = max(0, frame.minY - point.y, point.y - frame.maxY)
        return dx * dx + dy * dy
    }

    private static func distance(from first: NSRect, to second: NSRect) -> CGFloat {
        let dx = max(0, second.minX - first.maxX, first.minX - second.maxX)
        let dy = max(0, second.minY - first.maxY, first.minY - second.maxY)
        return dx * dx + dy * dy
    }

    private final class Collector {
        var monitors: [Monitor] = []
    }

    private struct Monitor {
        let handle: UnsafeMutableRawPointer
        let frame: NSRect
        let workArea: NSRect
        let name: String
        let identity: String
        let device: String
        let scale: CGFloat
        let frequency: Int
        let builtIn: Bool
        let primary: Bool

        init?(_ info: CraScreenInfo) {
            guard let handle = info.monitor, let name = info.name,
                  let identity = info.identity, let device = info.device else { return nil }
            self.handle = handle
            // Use lower-left native pixels with y increasing upwards until the
            // full monitor layout is anchored at the primary's lower left.
            frame = NSRect(x: info.frame.x, y: -info.frame.y - info.frame.height,
                           width: info.frame.width, height: info.frame.height)
            workArea = NSRect(x: info.workArea.x, y: -info.workArea.y - info.workArea.height,
                              width: info.workArea.width, height: info.workArea.height)
            self.name = String(decodingCString: name, as: UTF16.self)
            self.identity = String(decodingCString: identity, as: UTF16.self).lowercased()
            self.device = String(decodingCString: device, as: UTF16.self)
            scale = CGFloat(info.dpi) / 96
            frequency = Int(info.refreshHz)
            builtIn = info.builtIn != 0
            primary = info.primary != 0
        }
    }
}
#endif
