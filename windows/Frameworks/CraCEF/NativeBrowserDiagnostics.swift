#if os(Windows)
import Foundation
import WinSDK

@MainActor
private enum NativeBrowserDiagnostics {
    typealias Completion = (String?, String?) -> Void
    typealias Reply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    typealias Run = @convention(c) (Int32, UnsafeMutableRawPointer?, Reply) -> OpaquePointer?
    typealias Release = @convention(c) (OpaquePointer) -> Void

    struct Pending {
        let request: OpaquePointer
        let release: Release
        let completion: Completion
    }

    static var nextID: UInt = 0
    static var pending: [UInt: Pending] = [:]

    static var symbols: (Run, Release)? {
        guard !NativeHostedPages.stopping, let module = NativeHostedPages.api?.module,
              let run = GetProcAddress(module, "CraRequestHostedBrowserDiagnostic"),
              let release = GetProcAddress(module, "CraReleaseHostedBrowserDiagnostic") else { return nil }
        return (unsafeBitCast(run, to: Run.self), unsafeBitCast(release, to: Release.self))
    }

    static let reply: Reply = { context, result, error in
        MainActor.assumeIsolated {
            guard let context, let call = pending.removeValue(forKey: UInt(bitPattern: context)) else { return }
            let response = result.map { String(cString: $0) }
            let failure = error.map { String(cString: $0) }
            call.release(call.request)
            call.completion(response, failure)
        }
    }
}

extension CraCEFRuntime {
    public static func hasBrowserDevTools() -> Bool {
        NativeBrowserDiagnostics.symbols != nil
    }

    public static func sendBrowserDevToolsMethod(_ method: String, params: String, sessionID: String? = nil,
                                                 completion: @escaping (String?, String?) -> Void) {
        let diagnostic: Int32
        switch method {
        case "Browser.getVersion": diagnostic = 1
        case "SystemInfo.getInfo": diagnostic = 2
        default: completion(nil, "Unsupported Windows browser DevTools method: \(method)"); return
        }
        guard sessionID?.isEmpty != false else {
            completion(nil, "Browser diagnostics do not accept a DevTools session")
            return
        }
        if !params.isEmpty {
            guard params.utf8.count <= 4096,
                  let args = (try? JSONSerialization.jsonObject(with: Data(params.utf8))) as? [String: Any],
                  args.isEmpty else {
                completion(nil, "Browser diagnostics require an empty parameter object")
                return
            }
        }
        guard let (run, release) = NativeBrowserDiagnostics.symbols else {
            completion(nil, "Browser diagnostics are unavailable")
            return
        }
        NativeBrowserDiagnostics.nextID += 1
        let id = NativeBrowserDiagnostics.nextID
        guard let request = run(diagnostic, UnsafeMutableRawPointer(bitPattern: id), NativeBrowserDiagnostics.reply) else {
            completion(nil, "Could not dispatch browser diagnostics")
            return
        }
        NativeBrowserDiagnostics.pending[id] = .init(request: request, release: release, completion: completion)
    }

    static func stopNativeBrowserDiagnostics() {
        let calls = NativeBrowserDiagnostics.pending
        NativeBrowserDiagnostics.pending.removeAll()
        for call in calls.values {
            call.release(call.request)
            call.completion(nil, "Browser diagnostics stopped with Chromium")
        }
    }
}
#endif
