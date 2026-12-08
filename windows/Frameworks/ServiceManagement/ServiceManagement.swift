/// Login registration for the installed Cra launcher in the current Windows account.
public final class SMAppService {
    public enum Status: Equatable {
        case notRegistered
        case enabled
        case requiresApproval
        case notFound
    }

    public static let mainApp = SMAppService(registration: .installed)
    private let registration: WindowsLaunchAtLogin

    init(registration: WindowsLaunchAtLogin) { self.registration = registration }

    public var status: Status {
        guard registration.isInstalled else { return .notFound }
        return registration.isEnabled ? .enabled : .notRegistered
    }

    public func register() throws { try registration.setEnabled(true) }
    public func unregister() throws { try registration.setEnabled(false) }
}
