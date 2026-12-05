#if os(Windows) || CRA_TEST_NATIVE_SCREENSHOTS
import Dispatch

@MainActor
enum NativeHostedScreenshots {
    typealias Reply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    typealias Capture = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int, UnsafeMutableRawPointer?, Reply?) -> OpaquePointer?
    typealias Release = @convention(c) (OpaquePointer?) -> Void

    struct API {
        let capture: Capture
        let release: Release
    }

    static let pageChanged = #"{"code":-32000,"message":"the page changed during screenshot capture"}"#
    private static let invalidReply = #"{"code":-32000,"message":"Chromium returned an invalid screenshot result"}"#

    private struct Request {
        let handle: OpaquePointer
        let release: Release
        let complete: (UInt, String?, String?) -> Void
    }

    private static var nextToken: UInt = 0
    private static var pending: [UInt: Request] = [:]

    static func start(on page: OpaquePointer, params: String, api: API,
                      complete: @escaping (UInt, String?, String?) -> Void) -> UInt? {
        nextToken += 1
        let token = nextToken
        let params = Array(params.utf8)
        guard let handle = params.withUnsafeBytes({ bytes in
            api.capture(page, bytes.bindMemory(to: CChar.self).baseAddress, bytes.count,
                        UnsafeMutableRawPointer(bitPattern: token), callback)
        }) else { return nil }
        pending[token] = Request(handle: handle, release: api.release, complete: complete)
        return token
    }

    static func cancel(_ token: UInt) {
        finish(token, result: nil, error: pageChanged)
    }

    private static func finish(_ token: UInt, result: String?, error: String?) {
        guard let request = pending.removeValue(forKey: token) else { return }
        request.release(request.handle)
        if let error {
            request.complete(token, nil, error)
        } else if let result {
            request.complete(token, result, nil)
        } else {
            request.complete(token, nil, invalidReply)
        }
    }

    private static let callback: Reply = { context, result, error in
        guard let context else { return }
        let token = UInt(bitPattern: context)
        // The engine's strings are borrowed only during the C callback.
        let result = result.map { String(cString: $0) }
        let error = error.map { String(cString: $0) }
        DispatchQueue.main.async { finish(token, result: result, error: error) }
    }
}
#endif
