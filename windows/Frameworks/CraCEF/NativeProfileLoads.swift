#if os(Windows) || CRA_TEST_NATIVE_PROFILE_LOADS
import Dispatch

@MainActor
enum NativeProfileLoads {
    typealias Complete = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    typealias Ensure = @convention(c) (UnsafePointer<UInt16>?, UnsafeMutableRawPointer?, Complete?) -> OpaquePointer?
    typealias Release = @convention(c) (OpaquePointer?) -> Void

    private struct Request {
        let handle: OpaquePointer
        let release: Release
        let complete: (Bool) -> Void
    }

    private static var nextToken: UInt = 0
    private static var pending: [UInt: Request] = [:]

    static func start(folder: String, ensure: Ensure, release: Release,
                      complete: @escaping (Bool) -> Void) -> UInt? {
        nextToken += 1
        let token = nextToken
        let wide = Array(folder.utf16) + [0]
        guard let handle = wide.withUnsafeBufferPointer({
            ensure($0.baseAddress, UnsafeMutableRawPointer(bitPattern: token), callback)
        }) else { return nil }
        pending[token] = Request(handle: handle, release: release, complete: complete)
        return token
    }

    static func cancel(_ token: UInt) {
        guard let request = pending.removeValue(forKey: token) else { return }
        request.release(request.handle)
    }

    static func failPending() {
        for token in Array(pending.keys) {
            finish(token, loaded: false)
        }
    }

    private static func finish(_ token: UInt, loaded: Bool) {
        guard let request = pending.removeValue(forKey: token) else { return }
        request.release(request.handle)
        request.complete(loaded)
    }

    private static let callback: Complete = { context, loaded in
        guard let context else { return }
        let token = UInt(bitPattern: context)
        DispatchQueue.main.async { finish(token, loaded: loaded != 0) }
    }
}
#endif
