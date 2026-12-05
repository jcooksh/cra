// Compile with NativeProfileLoads.swift and -D CRA_TEST_NATIVE_PROFILE_LOADS.
import Dispatch

@MainActor
private enum ProfileFixture {
    static var requestedFolder: String?
    static var callback: NativeProfileLoads.Complete?
    static var cookie: UnsafeMutableRawPointer?
    static var requests = 0
    static var releases = 0
    static var reject = false

    static let ensure: NativeProfileLoads.Ensure = { folder, cookie, callback in
        if reject { return nil }
        guard let folder else { return nil }
        var length = 0
        while folder[length] != 0 { length += 1 }
        requestedFolder = String(decoding: UnsafeBufferPointer(start: folder, count: length), as: UTF16.self)
        Self.callback = callback
        Self.cookie = cookie
        requests += 1
        return OpaquePointer(bitPattern: requests)
    }

    static let release: NativeProfileLoads.Release = { handle in
        precondition(handle != nil)
        releases += 1
    }

    static func finish(loaded: Bool) {
        callback?(cookie, loaded ? 1 : 0)
    }
}

@main
struct ProfileRequestChecks {
    @MainActor
    static func main() async {
        var results: [Bool] = []
        func start() -> UInt? {
            NativeProfileLoads.start(folder: "Profile á", ensure: ProfileFixture.ensure, release: ProfileFixture.release) {
                results.append($0)
            }
        }

        ProfileFixture.reject = true
        precondition(start() == nil && ProfileFixture.releases == 0)
        ProfileFixture.reject = false
        let first = start()!
        precondition(ProfileFixture.requestedFolder == "Profile á")
        let stale = ProfileFixture.cookie
        let notify = ProfileFixture.callback!
        ProfileFixture.finish(loaded: true)
        precondition(results.isEmpty)
        NativeProfileLoads.cancel(first)
        NativeProfileLoads.cancel(first)

        let second = start()!
        precondition(stale != ProfileFixture.cookie)
        notify(stale, 1)
        ProfileFixture.finish(loaded: true)
        ProfileFixture.finish(loaded: true)
        await drainDispatchQueue()
        precondition(results == [true] && ProfileFixture.releases == 2)
        NativeProfileLoads.cancel(second)

        precondition(start() != nil)
        ProfileFixture.finish(loaded: false)
        await drainDispatchQueue()
        precondition(results == [true, false] && ProfileFixture.releases == 3)

        precondition(start() != nil && start() != nil)
        NativeProfileLoads.failPending()
        notify(ProfileFixture.cookie, 1)
        await drainDispatchQueue()
        precondition(results == [true, false, false, false] && ProfileFixture.releases == 5)
        print("PASS async profile completion, cancellation, stale delivery and shutdown")
    }

    @MainActor
    private static func drainDispatchQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
