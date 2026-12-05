#if os(Windows)
import Foundation
import WinSDK

/// The original Cra.mediaSession product method, scoped to the owned WebContents.
@MainActor
struct NativeHostedMediaSession {
    private typealias Event = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void
    private typealias Observe = @convention(c) (OpaquePointer, UnsafeMutableRawPointer?, Event?) -> Int32
    private typealias Reply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    private typealias Send = @convention(c) (OpaquePointer, UnsafePointer<CChar>?, UnsafeMutableRawPointer?, Reply?) -> Int32

    private let observe: Observe
    private let dispatch: Send

    init?(module: HMODULE) {
        guard let observe = GetProcAddress(module, "CraObserveHostedMediaSession"),
              let dispatch = GetProcAddress(module, "CraHostedMediaSession") else { return nil }
        self.observe = unsafeBitCast(observe, to: Observe.self)
        self.dispatch = unsafeBitCast(dispatch, to: Send.self)
    }

    func watch(_ page: OpaquePointer, token: UInt) -> Bool {
        observe(page, UnsafeMutableRawPointer(bitPattern: token), Self.receiveEvent) == 1
    }

    func unwatch(_ page: OpaquePointer) { _ = observe(page, nil, nil) }

    func send(_ parameters: String, on page: OpaquePointer) -> (result: String?, error: String?) {
        struct Request: Decodable { let action: String? }
        guard parameters.utf8.count <= 1_024,
              let request = try? JSONDecoder().decode(Request.self, from: Data(parameters.utf8)),
              request.action?.utf8.contains(0) != true else { return (nil, "invalid page media session parameters") }
        var result: String?
        let accepted = withUnsafeMutablePointer(to: &result) { output in
            if let action = request.action {
                return action.withCString { dispatch(page, $0, output, Self.receiveReply) }
            }
            return dispatch(page, nil, output, Self.receiveReply)
        }
        guard accepted == 1, let result else { return (nil, "unsupported action or unavailable page media session") }
        return (result, nil)
    }

    private static let receiveEvent: Event = { context, state, controllable in
        guard let context else { return }
        let token = UInt(bitPattern: context)
        DispatchQueue.main.async {
            NativeHostedPages.running[token]?.receiveNativeMediaSession(state: state, controllable: controllable != 0)
        }
    }

    private static let receiveReply: Reply = { context, json in
        guard let context, let json else { return }
        context.assumingMemoryBound(to: Optional<String>.self).pointee = String(cString: json)
    }
}
#endif
