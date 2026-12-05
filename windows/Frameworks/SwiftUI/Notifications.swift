import Foundation

public struct NotificationPublisher {
    let center: NotificationCenter
    let name: Notification.Name
    let object: AnyObject?

    func matches(_ other: Self) -> Bool {
        center === other.center && name == other.name && object === other.object
    }
}

public extension NotificationCenter {
    func publisher(for name: Notification.Name, object: AnyObject? = nil) -> NotificationPublisher {
        NotificationPublisher(center: self, name: name, object: object)
    }
}

public struct OnReceiveView<Content: View>: View {
    let content: Content
    let publisher: NotificationPublisher
    let action: (Notification) -> Void

    public var body: Never { fatalError("OnReceiveView is rendered by its host") }
}

public extension View {
    func onReceive(_ publisher: NotificationPublisher, perform action: @escaping (Notification) -> Void) -> OnReceiveView<Self> {
        OnReceiveView(content: self, publisher: publisher, action: action)
    }
}

final class HostedNotificationSubscription {
    private var token: NSObjectProtocol?
    let publisher: NotificationPublisher
    var action: (Notification) -> Void

    init(_ publisher: NotificationPublisher, action: @escaping (Notification) -> Void) {
        self.publisher = publisher
        self.action = action
        token = publisher.center.addObserver(forName: publisher.name, object: publisher.object, queue: .main) { [weak self] event in
            self?.action(event)
        }
    }

    deinit {
        if let token { publisher.center.removeObserver(token) }
    }
}
