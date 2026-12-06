#if os(Windows)
import Foundation
import WinSDK
import WinHost

public extension NSWorkspace {
    static let didActivateApplicationNotification = Notification.Name("NSWorkspaceDidActivateApplicationNotification")
    static let activeSpaceDidChangeNotification = Notification.Name("NSWorkspaceActiveSpaceDidChangeNotification")
    static let applicationUserInfoKey = "NSWorkspaceApplicationKey"

    /// The lock state of this process's own Windows session. nil means Windows
    /// could not determine its state.
    @MainActor var windowsSessionIsLocked: Bool? {
        switch craSessionLockState() {
        case 0: false
        case 1: true
        default: nil
        }
    }

    @MainActor var frontmostApplication: NSRunningApplication? {
        let observation = WorkspaceActivation.shared
        observation.start()
        return NSRunningApplication.owning(GetForegroundWindow())
    }
}

@MainActor final class WorkspaceActivation {
    static let shared = WorkspaceActivation()
    private var hook: HWINEVENTHOOK?
    private var last: NSRunningApplication?

    private init() {}

    func start() {
        guard hook == nil else { return }
        hook = SetWinEventHook(DWORD(EVENT_SYSTEM_FOREGROUND), DWORD(EVENT_SYSTEM_FOREGROUND), nil,
                               { _, _, window, object, child, _, _ in
            guard object == OBJID_WINDOW, child == CHILDID_SELF else { return }
            // OUTOFCONTEXT foreground notifications are delivered on the installing thread.
            MainActor.assumeIsolated { WorkspaceActivation.shared.changed(window) }
        }, 0, 0, DWORD(WINEVENT_OUTOFCONTEXT))
        last = NSRunningApplication.owning(GetForegroundWindow())
    }

    private func changed(_ window: HWND?) {
        guard let app = NSRunningApplication.owning(window) else {
            last = nil
            return
        }
        guard last?.isSameProcess(as: app) != true else { return }
        last = app
        NSWorkspace.shared.notifications.post(name: NSWorkspace.didActivateApplicationNotification,
                                               object: NSWorkspace.shared,
                                               userInfo: [NSWorkspace.applicationUserInfoKey: app])
    }

    func stop() {
        if let hook { _ = UnhookWinEvent(hook) }
        hook = nil
        last = nil
    }
}
#endif
