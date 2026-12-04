import Foundation

final class MainLoopChecks: @unchecked Sendable {
    private struct Watchdog {
        var slow: [UInt64] = []
        var hangs: [UInt64] = []
        var ticks = 0
        var backgroundAndInMode = true
    }

    private let lock = NSLock()
    private var watchdog = Watchdog()
    private var stallModes: [String] = []
    private var cpuNs: UInt64 = 0
    private var stoppedTicks = 0
    private lazy var observer = MainLoopObserver(stallMs: 1_200, slowMs: 100, hangMs: 850,
        onStall: { [weak self] _, _, mode in
            if Thread.isMainThread { self?.stallModes.append(mode) }
        },
        onSlow: { [weak self] _, pass, mode in self?.record(pass, mode: mode, hang: false) },
        onHang: { [weak self] _, pass, mode in self?.record(pass, mode: mode, hang: true) },
        onWatch: { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.watchdog.ticks += 1 }
        })

    func start() {
        observer.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            guard let self else { return }
            let cpuStart = MainLoopObserver.threadCPU()
            let now = Perf.now()
            while Perf.ms(since: now) < 80 {}
            Thread.sleep(forTimeInterval: 1.5)
            self.cpuNs = PerfClock.elapsed(from: cpuStart, to: MainLoopObserver.threadCPU())
        }
    }

    func check(_ report: (Bool, String) -> Void) {
        let drain = observer.drain()
        let sample = lock.withLock { watchdog }
        report(stallModes == ["kCFRunLoopDefaultMode"] && drain.passes.maxMs >= 1_200 && drain.callbacks > 0,
               "original run-loop observer recorded the completed native-pump stall on the main thread")
        report(sample.slow.count == 1 && sample.slow == sample.hangs && sample.backgroundAndInMode,
               "original watchdog reported slow and hang once each for the same active pass on its own thread")
        report(cpuNs > 0 && cpuNs < 1_000_000_000,
               "Windows thread CPU clock advanced during work and excluded the sleep interval")
        observer.stop()
    }

    func watchdogShouldBeStopped() {
        stoppedTicks = lock.withLock { watchdog.ticks }
    }

    func checkStopped(_ report: (Bool, String) -> Void) {
        let drained = observer.drain()
        let ticks = lock.withLock { watchdog.ticks }
        report(drained.callbacks == 0 && drained.passes.count == 0 && ticks == stoppedTicks,
               "stopping the original observer detached native callbacks and ended its watchdog")
    }

    private func record(_ pass: UInt64, mode: String, hang: Bool) {
        lock.withLock {
            if hang { watchdog.hangs.append(pass) } else { watchdog.slow.append(pass) }
            watchdog.backgroundAndInMode = watchdog.backgroundAndInMode && !Thread.isMainThread &&
                mode == "kCFRunLoopDefaultMode"
        }
    }
}
