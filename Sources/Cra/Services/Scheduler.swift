import Foundation
#if os(Windows)
import Dispatch
#endif

/// The clock behind every decision Cra makes from time: auto-archive, tab sleep, live folder
/// expiry, the command file poll. The app runs on `LiveScheduler`; a test host passes a manual
/// one and advances it, so a 30-minute timer runs in a millisecond (Tests/Support/ManualScheduler).
/// Animation and hover delays stay on Timer: they perform, they don't decide.
@MainActor
protocol Scheduler: AnyObject {
    var now: Date { get }
    @discardableResult func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
    @discardableResult func every(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
}

/// Cancels the work it came from; letting it go does not.
@MainActor
final class ScheduledWork {
    private var onCancel: (() -> Void)?
    private(set) var isCancelled = false
    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancel?()
        onCancel = nil
    }
}

@MainActor
final class LiveScheduler: Scheduler {
    static let shared = LiveScheduler()

    var now: Date { Date() }

    func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        timer(delay, repeats: false, work)
    }

    func every(_ interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        timer(interval, repeats: true, work)
    }

    private func timer(_ interval: TimeInterval, repeats: Bool, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        #if os(Windows)
        // Chromium drains the main dispatch queue on Windows. Its native message
        // loop does not drive Foundation's RunLoop timers.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let handle = ScheduledWork { timer.cancel() }
        let delay = max(0.0001, interval)
        if repeats {
            timer.schedule(deadline: .now() + delay, repeating: delay)
        } else {
            timer.schedule(deadline: .now() + delay)
        }
        timer.setEventHandler { [weak handle] in
            Task { @MainActor in if handle?.isCancelled == false { work() } }
        }
        timer.activate()
        return handle
        #else
        var timer: Timer?
        let handle = ScheduledWork { timer?.invalidate() }
        // A fire already queued on the main actor when the work is cancelled does not run. The
        // handle is weak so it isn't kept alive by its own timer, and a handle nobody kept still
        // runs: only cancel() stops the work (a dropped `after` used to never fire).
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: repeats) { [weak handle] _ in
            Task { @MainActor in if handle?.isCancelled != true { work() } }
        }
        return handle
        #endif
    }
}
