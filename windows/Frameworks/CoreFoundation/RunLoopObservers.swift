import Foundation

public struct CFRunLoopActivity: OptionSet, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let beforeWaiting = Self(rawValue: 1 << 5)
    public static let afterWaiting = Self(rawValue: 1 << 6)
    public static let exit = Self(rawValue: 1 << 7)
}

public enum CFRunLoopMode: String {
    case commonModes = "kCFRunLoopCommonModes"
    case defaultMode = "kCFRunLoopDefaultMode"
}

public final class CFRunLoopObserver {
    fileprivate let activities: CFRunLoopActivity
    fileprivate let repeats: Bool
    fileprivate let order: Int
    fileprivate let handler: (CFRunLoopObserver, CFRunLoopActivity) -> Void
    fileprivate var valid = true

    fileprivate init(activities: CFRunLoopActivity, repeats: Bool, order: Int,
                     handler: @escaping (CFRunLoopObserver, CFRunLoopActivity) -> Void) {
        self.activities = activities
        self.repeats = repeats
        self.order = order
        self.handler = handler
    }
}

/// The Windows application pump runs one common mode on the main thread.
/// Only the mode snapshot is accessed by the watchdog thread.
public final class CFRunLoop: @unchecked Sendable {
    fileprivate static let main = CFRunLoop()
    private let modeLock = NSLock()
    private var depth = 0
    fileprivate var observers: [(observer: CFRunLoopObserver, mode: CFRunLoopMode)] = []

    private init() {}

    fileprivate var currentMode: CFRunLoopMode? {
        modeLock.withLock { depth > 0 ? .defaultMode : nil }
    }

    public func runWindowsPump<R>(_ run: () -> R) -> R {
        precondition(Thread.isMainThread)
        modeLock.withLock { depth += 1 }
        defer {
            notify(.exit)
            modeLock.withLock { depth -= 1 }
        }
        return run()
    }

    public func notify(_ activity: CFRunLoopActivity) {
        precondition(Thread.isMainThread)
        // Callbacks may invalidate registrations while a pass is in progress.
        for (observer, _) in observers where observer.valid && observer.activities.contains(activity) {
            if !observer.repeats { CFRunLoopObserverInvalidate(observer) }
            observer.handler(observer, activity)
        }
    }
}

public func CFRunLoopGetMain() -> CFRunLoop { .main }

public func CFRunLoopCopyCurrentMode(_ loop: CFRunLoop) -> CFRunLoopMode? { loop.currentMode }

public func CFRunLoopObserverCreateWithHandler(
    _ allocator: Never?, _ activities: UInt, _ repeats: Bool, _ order: Int,
    _ handler: @escaping (CFRunLoopObserver, CFRunLoopActivity) -> Void
) -> CFRunLoopObserver? {
    let requested = CFRunLoopActivity(rawValue: activities)
    let supported: CFRunLoopActivity = [.beforeWaiting, .afterWaiting, .exit]
    guard !requested.isEmpty, supported.isSuperset(of: requested) else { return nil }
    return CFRunLoopObserver(activities: requested, repeats: repeats, order: order, handler: handler)
}

public func CFRunLoopAddObserver(_ loop: CFRunLoop, _ observer: CFRunLoopObserver, _ mode: CFRunLoopMode) {
    precondition(Thread.isMainThread)
    guard observer.valid, !loop.observers.contains(where: { $0.observer === observer }) else { return }
    loop.observers.append((observer, mode))
    loop.observers.sort { $0.observer.order < $1.observer.order }
}

public func CFRunLoopRemoveObserver(_ loop: CFRunLoop, _ observer: CFRunLoopObserver, _ mode: CFRunLoopMode) {
    precondition(Thread.isMainThread)
    loop.observers.removeAll { $0.observer === observer && $0.mode == mode }
}

public func CFRunLoopObserverInvalidate(_ observer: CFRunLoopObserver) {
    precondition(Thread.isMainThread)
    observer.valid = false
    CFRunLoop.main.observers.removeAll { $0.observer === observer }
}
