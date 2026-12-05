#if os(Windows) || CRA_TEST_NATIVE_EVALUATION
import Dispatch

@MainActor
enum NativeHostedEvaluation {
    typealias IsCurrent = @convention(c) (UnsafeMutableRawPointer?) -> Int32
    typealias Reply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    typealias Evaluate = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int, UnsafeMutableRawPointer?, IsCurrent?, Reply?) -> OpaquePointer?
    typealias Release = @convention(c) (OpaquePointer?) -> Void

    struct API {
        let evaluate: Evaluate
        let release: Release
    }

    static let retired = #"{"code":-32000,"message":"the page evaluation was retired"}"#
    private static let invalidReply = #"{"code":-32000,"message":"Chromium returned an invalid evaluation result"}"#

    private struct Request {
        let handle: OpaquePointer
        let release: Release
        let current: () -> Bool
        let complete: (UInt, String?, String?) -> Void
    }

    private static var nextToken: UInt = 0
    private static var pending: [UInt: Request] = [:]

    static func start(on page: OpaquePointer, params: String, api: API, current: @escaping () -> Bool,
                      complete: @escaping (UInt, String?, String?) -> Void) -> UInt? {
        guard current(), params.utf8.count <= 256 * 1024 else { return nil }
        nextToken += 1
        let token = nextToken
        let params = Array(params.utf8)
        guard let handle = params.withUnsafeBytes({ bytes in
            api.evaluate(page, bytes.bindMemory(to: CChar.self).baseAddress, bytes.count,
                         UnsafeMutableRawPointer(bitPattern: token), check, callback)
        }) else { return nil }
        pending[token] = Request(handle: handle, release: api.release, current: current, complete: complete)
        return token
    }

    static func cancel(_ token: UInt) {
        finish(token, result: nil, error: retired)
    }

    private static func finish(_ token: UInt, result: String?, error: String?) {
        guard let request = pending.removeValue(forKey: token) else { return }
        request.release(request.handle)
        if let error {
            request.complete(token, nil, error)
        } else if !request.current() {
            request.complete(token, nil, retired)
        } else if let result {
            request.complete(token, result, nil)
        } else {
            request.complete(token, nil, invalidReply)
        }
    }

    private static let check: IsCurrent = { context in
        guard let context else { return 0 }
        return MainActor.assumeIsolated {
            pending[UInt(bitPattern: context)]?.current() == true ? 1 : 0
        }
    }

    private static let callback: Reply = { context, result, error in
        guard let context else { return }
        let token = UInt(bitPattern: context)
        let result = result.map { String(cString: $0) }
        let error = error.map { String(cString: $0) }
        DispatchQueue.main.async { finish(token, result: result, error: error) }
    }
}
#endif
