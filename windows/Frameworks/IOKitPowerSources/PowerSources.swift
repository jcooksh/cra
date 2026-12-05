import CraPowerNative
import Dispatch
import Foundation

public let kIOPMBatteryPowerKey = "Battery Power"
public typealias IOPowerSourceCallbackType = @convention(c) (UnsafeMutableRawPointer?) -> Void

public final class IOPowerSourceInfo {
    fileprivate let type: NSString
    fileprivate init(type: NSString) { self.type = type }
}

public func IOPSCopyPowerSourcesInfo() -> Unmanaged<IOPowerSourceInfo>? {
    switch craPowerSourceStatus() {
    case Int32(CraPowerAC): return .passRetained(IOPowerSourceInfo(type: "AC Power"))
    case Int32(CraPowerBattery): return .passRetained(IOPowerSourceInfo(type: kIOPMBatteryPowerKey as NSString))
    default: return nil
    }
}

public func IOPSGetProvidingPowerSourceType(_ info: IOPowerSourceInfo) -> Unmanaged<NSString>? {
    .passUnretained(info.type)
}

public enum CFRunLoop { case main }
public enum CFRunLoopMode { case defaultMode }

private final class PowerSignal: @unchecked Sendable {
    let source = DispatchSource.makeUserDataAddSource(queue: .main)
    private let lock = NSLock()
    private var latest = Int32(CraPowerUnknown)

    func receive(_ powerSource: Int32) {
        lock.withLock { latest = powerSource }
        source.add(data: 1)
    }

    var current: Int32 { lock.withLock { latest } }
}

enum WindowsPowerNotification {
    @MainActor static private(set) var count = 0
    @MainActor static private(set) var source = Int32(CraPowerUnknown)

    @MainActor static func record(_ value: Int32, count events: UInt) {
        count += Int(clamping: events)
        source = value
    }
}

public final class CFRunLoopSource {
    private let signal: PowerSignal
    private let token: UInt
    private var scheduled = false

    fileprivate init?(callback: IOPowerSourceCallbackType, context: UnsafeMutableRawPointer?) {
        let signal = PowerSignal()
        signal.source.setEventHandler { [weak signal] in
            guard let signal else { return }
            MainActor.assumeIsolated {
                WindowsPowerNotification.record(signal.current, count: signal.source.data)
                callback(context)
            }
        }
        let token = craPowerSubscribe({ context, value in
            guard let context else { return }
            Unmanaged<PowerSignal>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, Unmanaged.passUnretained(signal).toOpaque())
        guard token != 0 else {
            signal.source.cancel()
            signal.source.activate()
            return nil
        }
        self.signal = signal
        self.token = token
    }

    fileprivate func schedule() {
        guard !scheduled else { return }
        scheduled = true
        signal.source.activate()
    }

    deinit {
        // The native delivery gate returns only after the callback stops using
        // the Swift context. The dispatch source may still have a queued signal.
        craPowerUnsubscribe(token)
        signal.source.cancel()
        if !scheduled { signal.source.activate() }
    }
}

public func IOPSNotificationCreateRunLoopSource(_ callback: IOPowerSourceCallbackType,
                                                _ context: UnsafeMutableRawPointer?) -> Unmanaged<CFRunLoopSource>? {
    CFRunLoopSource(callback: callback, context: context).map(Unmanaged.passRetained)
}

@MainActor public func CFRunLoopGetMain() -> CFRunLoop { .main }

@MainActor public func CFRunLoopAddSource(_ runLoop: CFRunLoop, _ source: CFRunLoopSource, _ mode: CFRunLoopMode) {
    source.schedule()
}

/// Windows suspend and resume events delivered on the application's main queue.
public final class WindowsSystemPowerObservation {
    public enum Event: Equatable, Sendable { case willSleep, didWake }

    private final class Callback: Sendable {
        let handler: @MainActor @Sendable (Event) -> Void

        init(_ handler: @escaping @MainActor @Sendable (Event) -> Void) { self.handler = handler }
    }

    private let callback: Callback
    private let token: UInt

    public init?(_ handler: @escaping @MainActor @Sendable (Event) -> Void) {
        let callback = Callback(handler)
        let token = craSystemPowerSubscribe({ context, value in
            guard let context else { return }
            let event: Event
            switch value {
            case Int32(CraSystemWillSleep): event = .willSleep
            case Int32(CraSystemDidWake): event = .didWake
            default: return
            }
            let callback = Unmanaged<Callback>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak callback] in callback?.handler(event) }
        }, Unmanaged.passUnretained(callback).toOpaque())
        guard token != 0 else { return nil }
        self.callback = callback
        self.token = token
    }

    deinit { craSystemPowerUnsubscribe(token) }
}
