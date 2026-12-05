import CraWindowsBrowserEntry
import Dispatch
import Foundation
import WinSDK

/// Adapts the native launcher's single browser UI thread to Cra's Swift startup.
@MainActor
public enum CraWindowsBrowserHost {
    private static var current: Session?

    public static var chromeModule: HMODULE? { current?.chromeModule }

    /// Releases browser-side resources while Chromium still owns its UI thread.
    public static func whenStopping(_ handler: @MainActor @escaping () -> Void) {
        guard let current else { preconditionFailure("Chromium requires the native Windows launcher") }
        current.whenStopping(handler)
    }

    public nonisolated static func run(
        _ startup: UnsafePointer<CraWindowsBrowserStartup>?,
        launchURLs: [URL] = [],
        didBecomeReady: @MainActor @escaping () -> Void,
        launch: @MainActor () -> Void
    ) -> Int32 {
        guard Thread.isMainThread, let startup,
              startup.pointee.size >= MemoryLayout<CraWindowsBrowserStartup>.size else { return 1 }
        return MainActor.assumeIsolated {
            guard current == nil, let session = Session(startup.pointee, launchURLs: launchURLs, didBecomeReady: didBecomeReady) else { return 1 }
            current = session
            defer { current = nil }
            // Force Swift Dispatch to load its main queue before resolving its Windows pump.
            return withExtendedLifetime(DispatchQueue.main) {
                let name = Array("dispatch.dll".utf16) + [0]
                var dispatch: HMODULE?
                guard GetModuleHandleExW(0, name, &dispatch), let dispatch else { return 1 }
                defer { _ = FreeLibrary(dispatch) }
                guard session.registerLifecycle(dispatch: dispatch) else { return 1 }
                launch()
                if session.result == session.processNotifiedExitCode { return 0 }
                return session.result ?? 1
            }
        }
    }

    @MainActor
    private final class Session {
        private enum Phase { case registered, running, ready, stopping, returned }

        let chromeModule: HMODULE
        let processNotifiedExitCode: Int32
        private let runEngine: CraRunWindowsEngineFn
        private let context: UnsafeMutableRawPointer?
        private let didBecomeReady: @MainActor () -> Void
        private let launchURLs: [URL]
        var relaunchHandler: (@MainActor ([String]) -> Void)?
        private var phase = Phase.registered
        private var readyHandlers: [@MainActor () -> Void] = []
        private var stoppingHandlers: [@MainActor () -> Void] = []
        private(set) var result: Int32?

        init?(_ startup: CraWindowsBrowserStartup, launchURLs: [URL], didBecomeReady: @MainActor @escaping () -> Void) {
            guard let module = startup.chrome_module, let run = startup.run_engine else { return nil }
            chromeModule = module.assumingMemoryBound(to: HINSTANCE__.self)
            processNotifiedExitCode = startup.process_notified_exit_code
            runEngine = run
            context = startup.context
            self.didBecomeReady = didBecomeReady
            self.launchURLs = launchURLs
        }

        func registerLifecycle(dispatch: HMODULE) -> Bool {
            guard let configure = GetProcAddress(chromeModule, "CraConfigureEngineLifecycleWithDispatch"),
                  let relaunch = GetProcAddress(chromeModule, "CraConfigureHostedRelaunch"),
                  let getHandle = GetProcAddress(dispatch, "_dispatch_get_main_queue_handle_4CF"),
                  let drain = GetProcAddress(dispatch, "_dispatch_main_queue_callback_4CF") else { return false }
            let mainQueueHandle = unsafeBitCast(getHandle, to: (@convention(c) () -> HANDLE?).self)
            guard let event = mainQueueHandle(), event != INVALID_HANDLE_VALUE else { return false }
            let configureLifecycle = unsafeBitCast(configure, to: CraConfigureEngineLifecycleWithDispatchFn.self)
            let drainMainQueue = unsafeBitCast(drain, to: CraEngineDispatchCallback.self)
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard configureLifecycle(context, { context in
                guard let context, Thread.isMainThread else { return }
                MainActor.assumeIsolated { Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().browserReady() }
            }, { context in
                guard let context, Thread.isMainThread else { return }
                MainActor.assumeIsolated { Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().browserStopping() }
            }, event, drainMainQueue) == 1 else { return false }

            let configureRelaunch = unsafeBitCast(relaunch, to: CraConfigureHostedRelaunchFn.self)
            let urls = launchURLs.map(\.absoluteString).joined(separator: "\n")
            return urls.withCString { projection in
                configureRelaunch(context, { context, payload, size in
                    guard let context, Thread.isMainThread, let payload else { return }
                    let message = String(decoding: UnsafeRawBufferPointer(start: payload, count: size), as: UTF8.self)
                    MainActor.assumeIsolated {
                        Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().receiveRelaunch(message)
                    }
                }, projection, urls.utf8.count) == 1
            }
        }

        private func receiveRelaunch(_ message: String) {
            // Chromium unlocks ProcessSingleton after PostBrowserStart, which
            // runs the ready callback and bootstraps the original AppDelegate.
            guard phase == .ready else { return }
            relaunchHandler?(message.split(separator: "\n").map(String.init))
        }

        func whenReady(_ handler: @MainActor @escaping () -> Void) {
            switch phase {
            case .registered, .running: readyHandlers.append(handler)
            case .ready: handler()
            case .stopping, .returned: break
            }
        }

        func whenStopping(_ handler: @MainActor @escaping () -> Void) {
            switch phase {
            case .registered, .running, .ready: stoppingHandlers.append(handler)
            case .stopping, .returned: break
            }
        }

        func runMessageLoop() {
            precondition(phase == .registered)
            phase = .running
            result = runEngine(context)
            phase = .returned
            readyHandlers.removeAll()
            stoppingHandlers.removeAll()
        }

        private func browserReady() {
            guard phase == .running else { return }
            phase = .ready
            let handlers = readyHandlers
            readyHandlers.removeAll()
            for handler in handlers { handler() }
            didBecomeReady()
        }

        private func browserStopping() {
            guard phase == .running || phase == .ready else { return }
            phase = .stopping
            relaunchHandler = nil
            readyHandlers.removeAll()
            let handlers = stoppingHandlers
            stoppingHandlers.removeAll()
            for handler in handlers { handler() }
        }
    }

    fileprivate static func whenReady(_ handler: @MainActor @escaping () -> Void) {
        guard let current else { preconditionFailure("Chromium requires the native Windows launcher") }
        current.whenReady(handler)
    }

    fileprivate static func setRelaunchHandler(_ handler: @MainActor @escaping ([String]) -> Void) {
        current?.relaunchHandler = handler
    }

    fileprivate static func runMessageLoop() {
        guard let current else { preconditionFailure("Chromium requires the native Windows launcher") }
        current.runMessageLoop()
    }

    fileprivate static func anotherInstanceWasNotified() -> Bool {
        guard let current, let result = current.result else { return false }
        return result == current.processNotifiedExitCode
    }
}

extension CraCEFRuntime {
    public static func setRelaunchHandler(_ handler: @MainActor @escaping ([String]) -> Void) {
        CraWindowsBrowserHost.setRelaunchHandler(handler)
    }

    public static func whenReady(_ handler: @MainActor @escaping () -> Void) {
        CraWindowsBrowserHost.whenReady(handler)
    }

    public static func runMessageLoop() { CraWindowsBrowserHost.runMessageLoop() }

    public static func anotherInstanceWasNotified() -> Bool { CraWindowsBrowserHost.anotherInstanceWasNotified() }

    public static func shutdown() {
        // Chromium's own message-loop exit has already shut down the engine.
    }
}
