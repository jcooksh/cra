#if os(Windows)
import CraCEF
import CraWindowsBrowserEntry
import Foundation
import WinSDK

/// Holds Chromium's profile lock during Cra's pre-start maintenance.
final class WindowsProfileMaintenance {
    private var lock: HANDLE?

    @MainActor init?(profile: URL) {
        guard let module = CraWindowsBrowserHost.chromeModule,
              let acquire = GetProcAddress(module, "CraAcquireHostedProfileMaintenance") else { return nil }
        let path = Array(profile.path.utf16)
        guard !path.contains(0) else { return nil }
        let acquireLock = unsafeBitCast(acquire, to: CraAcquireHostedProfileMaintenanceFn.self)
        guard let lock = acquireLock(path + [0]), lock != INVALID_HANDLE_VALUE else { return nil }
        self.lock = lock
    }

    deinit { finish() }

    func finish() {
        guard let lock else { return }
        self.lock = nil
        _ = CloseHandle(lock)
    }
}
#endif
