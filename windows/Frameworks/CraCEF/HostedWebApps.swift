#if os(Windows)
import Foundation
import WinSDK

extension CraCEFRuntime {
    private typealias RowsReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int) -> Void
    private typealias VisitApps = @convention(c) (UnsafePointer<UInt16>?, UnsafeMutableRawPointer?, RowsReply) -> Void
    private typealias OpenApp = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>) -> Int32
    private typealias RemoveReply = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private typealias RemoveApp = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>, UnsafeMutableRawPointer?, RemoveReply) -> Void
    private typealias LinkReply = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    private typealias SetLinkHandler = @convention(c) (LinkReply?) -> Int32

    private static var nextRemovalID: UInt = 0
    private static var pendingRemovals: [UInt: (Bool) -> Void] = [:]
    private static var webAppLinkHandler: ((String, String, String) -> Bool)?

    public static func installedApps(forProfile path: String?) -> [[String: Any]] {
        withPreferenceProfile(path, fallback: []) { module, folder in
            guard let address = GetProcAddress(module, "CraVisitHostedWebApps") else { return [] }
            var rows: [[String: Any]] = []
            withUnsafeMutablePointer(to: &rows) { output in
                unsafeBitCast(address, to: VisitApps.self)(folder, output) { context, bytes, count in
                    guard let context, let bytes, count > 0 else { return }
                    context.assumingMemoryBound(to: [[String: Any]].self).pointee =
                        (try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: count))) as? [[String: Any]] ?? []
                }
            }
            return rows
        }
    }

    public static func launchApp(_ id: String, profilePath path: String?) -> Bool {
        guard !id.isEmpty, !id.utf8.contains(0) else { return false }
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraOpenHostedWebApp") else { return false }
            return unsafeBitCast(address, to: OpenApp.self)(folder, id) == 1
        }
    }

    public static func uninstallApp(_ id: String, profilePath path: String?, completion: @escaping (Bool) -> Void) {
        guard !id.isEmpty, !id.utf8.contains(0) else { completion(false); return }
        let accepted = withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraRemoveHostedWebApp") else { return false }
            nextRemovalID += 1
            let token = nextRemovalID
            pendingRemovals[token] = completion
            unsafeBitCast(address, to: RemoveApp.self)(folder, id, UnsafeMutableRawPointer(bitPattern: token), removalReply)
            return true
        }
        if !accepted { completion(false) }
    }

    public static func setInstalledAppLinkHandler(_ handler: ((String, String, String) -> Bool)?) {
        webAppLinkHandler = handler
        applyInstalledAppLinkHandler()
    }

    static func applyInstalledAppLinkHandler() {
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraSetHostedWebAppLinkHandler") else { return }
        _ = unsafeBitCast(address, to: SetLinkHandler.self)(webAppLinkHandler == nil ? nil : handleWebAppLink)
    }

    static func stopInstalledApps() {
        setInstalledAppLinkHandler(nil)
        let completions = pendingRemovals
        pendingRemovals.removeAll()
        for done in completions.values { done(false) }
        NativeHostedAppInstalls.stop()
    }

    private static let removalReply: RemoveReply = { context, removed in
        MainActor.assumeIsolated {
            guard let context else { return }
            pendingRemovals.removeValue(forKey: UInt(bitPattern: context))?(removed == 1)
        }
    }

    private static let handleWebAppLink: LinkReply = { url, scope, folder in
        MainActor.assumeIsolated {
            guard let url, let scope, let folder, let handler = webAppLinkHandler else { return 0 }
            return handler(String(cString: url), String(cString: scope), String(cString: folder)) ? 1 : 0
        }
    }
}

@MainActor
enum NativeHostedAppInstalls {
    private typealias PreviewReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int) -> Void
    private typealias ReadPreview = @convention(c) (OpaquePointer, UnsafeMutableRawPointer?, PreviewReply) -> Void
    private typealias InstallReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    private typealias CompleteInstall = @convention(c) (OpaquePointer, UnsafePointer<UInt16>?, UnsafeMutableRawPointer?, InstallReply) -> Void

    private static var nextRequestID: UInt = 0
    private static var previews: [UInt: ([String: Any]?) -> Void] = [:]
    private static var installs: [UInt: (String?) -> Void] = [:]

    static func prepare(module: HMODULE, page: OpaquePointer, completion: @escaping ([String: Any]?) -> Void) {
        guard let address = GetProcAddress(module, "CraReadHostedWebAppInstall") else { completion(nil); return }
        nextRequestID += 1
        let token = nextRequestID
        previews[token] = completion
        unsafeBitCast(address, to: ReadPreview.self)(page, UnsafeMutableRawPointer(bitPattern: token), previewReply)
    }

    private static let previewReply: PreviewReply = { context, bytes, count in
        MainActor.assumeIsolated {
            guard let context, let done = previews.removeValue(forKey: UInt(bitPattern: context)) else { return }
            guard let bytes, count > 0,
                  var row = (try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: count))) as? [String: Any] else {
                done(nil)
                return
            }
            if let icon = row["icon"] as? String { row["icon"] = Data(base64Encoded: icon) }
            done(row)
        }
    }

    static func finish(module: HMODULE, page: OpaquePointer, name: String?, completion: @escaping (String?) -> Void) {
        guard name?.utf16.contains(0) != true,
              let address = GetProcAddress(module, "CraCompleteHostedWebAppInstall") else { completion(nil); return }
        nextRequestID += 1
        let token = nextRequestID
        installs[token] = completion
        let name = Array((name ?? "").utf16) + [0]
        name.withUnsafeBufferPointer { name in
            unsafeBitCast(address, to: CompleteInstall.self)(page, name.baseAddress,
                                                               UnsafeMutableRawPointer(bitPattern: token), installReply)
        }
    }

    private static let installReply: InstallReply = { context, id in
        MainActor.assumeIsolated {
            guard let context else { return }
            installs.removeValue(forKey: UInt(bitPattern: context))?(id.map { String(cString: $0) })
        }
    }

    static func stop() {
        let pendingPreviews = previews
        let pendingInstalls = installs
        previews.removeAll()
        installs.removeAll()
        for done in pendingPreviews.values { done(nil) }
        for done in pendingInstalls.values { done(nil) }
    }
}
#endif
