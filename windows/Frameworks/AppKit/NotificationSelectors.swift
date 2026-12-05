#if os(Windows)
import Foundation

public extension NotificationCenter {
    /// Foundation invokes a selector observer on the posting thread. Use a
    /// block token with the same delivery, and borrow the target only for dispatch.
    func addObserver(_ observer: AnyObject, selector: Selector, name: Notification.Name?, object: Any?) {
        NotificationSelectors.shared.add(to: self, observer: observer, selector: selector,
                                         name: name, source: object.map { $0 as AnyObject })
    }

    func removeObserver(_ observer: AnyObject, name: Notification.Name? = nil, object: Any? = nil) {
        NotificationSelectors.shared.remove(from: self, observer: observer, name: name, source: object)
        // The Any overload is Foundation's. This also accepts ordinary block tokens.
        removeObserver(observer as Any, name: name, object: object)
    }
}

private final class NotificationSelectorRegistration: @unchecked Sendable {
    let id = UUID()
    weak var center: NotificationCenter?
    weak var observer: AnyObject?
    weak var source: AnyObject?
    let filtered: Bool
    let name: Notification.Name?
    let selector: Selector
    var token: (any NSObjectProtocol)?

    init(center: NotificationCenter, observer: AnyObject, selector: Selector,
         name: Notification.Name?, source: AnyObject?) {
        self.center = center
        self.observer = observer
        self.selector = selector
        self.name = name
        self.source = source
        filtered = source != nil
    }

    var expired: Bool { center == nil || observer == nil || (filtered && source == nil) }

    func receive(_ notification: Notification) {
        guard let observer, !expired else {
            NotificationSelectors.shared.remove(id)
            return
        }
        if filtered {
            guard let source, let object = notification.object, (object as AnyObject) === source else { return }
        }
        selector.perform(on: observer, sender: notification as NSNotification)
    }

    func invalidate() {
        if let token { center?.removeObserver(token as Any, name: nil, object: nil) }
    }
}

/// A center owns the block token while this registry keeps the selector
/// registration. Neither side owns the observer or the filtered source.
private final class NotificationSelectors: @unchecked Sendable {
    static let shared = NotificationSelectors()
    private let lock = NSLock()
    private var live: [UUID: NotificationSelectorRegistration] = [:]

    func add(to center: NotificationCenter, observer: AnyObject, selector: Selector,
             name: Notification.Name?, source: AnyObject?) {
        let entry = NotificationSelectorRegistration(center: center, observer: observer, selector: selector,
                                                     name: name, source: source)
        let stale = lock.withLock {
            let stale = live.values.filter(\.expired)
            for entry in stale { live.removeValue(forKey: entry.id) }
            entry.token = center.addObserver(forName: name, object: nil, queue: nil) { [weak entry] in
                entry?.receive($0)
            }
            live[entry.id] = entry
            return stale
        }
        stale.forEach { $0.invalidate() }
    }

    func remove(from center: NotificationCenter, observer: AnyObject, name: Notification.Name?, source: Any?) {
        let source = source.map { $0 as AnyObject }
        let removed = lock.withLock {
            let removed = live.values.filter { entry in
                entry.expired || (entry.center === center && entry.observer === observer &&
                    (name == nil || entry.name == name) && (source == nil || entry.source === source))
            }
            for entry in removed { live.removeValue(forKey: entry.id) }
            return removed
        }
        removed.forEach { $0.invalidate() }
    }

    func remove(_ id: UUID) {
        let entry = lock.withLock { live.removeValue(forKey: id) }
        entry?.invalidate()
    }
}
#endif
