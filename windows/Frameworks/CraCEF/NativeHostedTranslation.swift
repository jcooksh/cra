#if os(Windows)
import Foundation
import WinSDK

@MainActor
struct NativeHostedTranslation {
    enum Command: String {
        case state = "Cra.getTranslateState"
        case translate = "Cra.translatePage"
        case revert = "Cra.revertTranslation"
        case neverSite = "Cra.neverTranslateSite"
    }

    typealias ReplyCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    typealias EventCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    typealias Run = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeMutableRawPointer?, ReplyCallback?) -> Int32
    typealias Observe = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, EventCallback?) -> Int32

    struct Reply {
        var result: String?
        var error: String?
    }

    private let run: Run
    private let observe: Observe

    init?(module: HMODULE) {
        guard let run = GetProcAddress(module, "CraRunHostedTranslation"),
              let observe = GetProcAddress(module, "CraObserveHostedTranslation") else { return nil }
        self.run = unsafeBitCast(run, to: Run.self)
        self.observe = unsafeBitCast(observe, to: Observe.self)
    }

    func send(_ command: Command, parameters: String, on page: OpaquePointer) -> Reply {
        guard !parameters.utf8.contains(0) else {
            return Reply(error: #"{"code":-32602,"message":"translation parameters contain a NUL"}"#)
        }
        var reply = Reply()
        let accepted = command.rawValue.withCString { method in
            parameters.withCString { params in
                withUnsafeMutablePointer(to: &reply) { context in
                    run(page, method, params, UnsafeMutableRawPointer(context), Self.receiveReply)
                }
            }
        }
        guard accepted != 0, reply.result != nil || reply.error != nil else {
            return Reply(error: #"{"code":-32000,"message":"page translation is unavailable"}"#)
        }
        return reply
    }

    func watch(_ page: OpaquePointer, token: UInt) {
        _ = observe(page, UnsafeMutableRawPointer(bitPattern: token), Self.receiveEvent)
    }

    func unwatch(_ page: OpaquePointer) {
        _ = observe(page, nil, nil)
    }

    private static let receiveReply: ReplyCallback = { context, result, error in
        guard let context else { return }
        context.assumingMemoryBound(to: Reply.self).pointee = Reply(
            result: result.map { String(cString: $0) }, error: error.map { String(cString: $0) })
    }

    private static let receiveEvent: EventCallback = { context, url, state in
        guard let context, let url else { return }
        let token = UInt(bitPattern: context)
        let address = String(cString: url)
        let json = state.map { String(cString: $0) }
        DispatchQueue.main.async {
            NativeHostedPages.running[token]?.receiveNativeTranslation(address: address, state: json)
        }
    }
}
#endif
