import Dispatch
import Foundation
import WinSDK

@MainActor
enum NativeHostedPluginFetch {
    enum Mode: String {
        case plugin = "CraStartHostedPluginFetch"
        case preview = "CraStartHostedPreviewFetch"
    }

    private typealias Reply = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?, UnsafePointer<UInt8>?, Int) -> Void
    private typealias Start = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>?, UnsafePointer<UInt8>?,
        Int, UnsafeMutableRawPointer?, Reply) -> OpaquePointer?
    private typealias Release = @convention(c) (OpaquePointer?) -> Void

    private final class Request {
        let url: String
        let release: Release
        let completion: (Int, String, String, String) -> Void
        var profileLoad: UInt?
        var handle: OpaquePointer?

        init(url: String, release: Release, completion: @escaping (Int, String, String, String) -> Void) {
            self.url = url
            self.release = release
            self.completion = completion
        }
    }

    private static var nextToken: UInt = 0
    private static var requests: [UInt: Request] = [:]

    static func start(url: String, headers: [String: String]?, profilePath: String?, mode: Mode = .plugin,
                      completion: @escaping (Int, String, String, String) -> Void) -> (@MainActor () -> Void) {
        guard !NativeHostedPages.stopping, let engine = CraWindowsBrowserHost.chromeModule,
              let profile = NativeHostedPages.api, profile.module == engine, !url.utf8.contains(0),
              let begin = GetProcAddress(engine, mode.rawValue),
              let end = GetProcAddress(engine, "CraReleaseHostedPluginFetch"),
              let encoded = try? JSONEncoder().encode(headers ?? [:]) else {
            completion(0, url, "", "")
            return {}
        }
        var folder: String?
        if let profilePath, !profilePath.isEmpty {
            guard let leaf = NativeProfileFolder.leaf(for: profilePath, under: profile.root) else {
                completion(0, url, "", "")
                return {}
            }
            if leaf.caseInsensitiveCompare("Default") != .orderedSame { folder = leaf }
        }

        let beginRequest = unsafeBitCast(begin, to: Start.self)
        nextToken += 1
        let token = nextToken
        let request = Request(url: url, release: unsafeBitCast(end, to: Release.self), completion: completion)
        requests[token] = request
        if let folder {
            request.profileLoad = NativeProfileLoads.start(folder: folder, ensure: profile.ensureProfile,
                                                           release: profile.releaseProfile) { loaded in
                guard let request = requests[token] else { return }
                request.profileLoad = nil
                if loaded && !NativeHostedPages.stopping {
                    startNetwork(token, folder: folder, headers: encoded, begin: beginRequest)
                } else {
                    finish(token, status: 0)
                }
            }
            if request.profileLoad == nil { finish(token, status: 0) }
        } else {
            startNetwork(token, folder: nil, headers: encoded, begin: beginRequest)
        }
        return { _ = remove(token) }
    }

    static func stop() {
        for token in Array(requests.keys) { finish(token, status: 0) }
    }

    private static func startNetwork(_ token: UInt, folder: String?, headers: Data, begin: Start) {
        guard let request = requests[token] else { return }
        let wide = folder.map { Array($0.utf16) + [0] } ?? []
        request.handle = wide.withUnsafeBufferPointer { profile in
            headers.withUnsafeBytes { bytes in
                begin(wide.isEmpty ? nil : profile.baseAddress, request.url,
                      bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                      UnsafeMutableRawPointer(bitPattern: token), received)
            }
        }
        if request.handle == nil { finish(token, status: 0) }
    }

    private static func remove(_ token: UInt) -> Request? {
        guard let request = requests.removeValue(forKey: token) else { return nil }
        if let load = request.profileLoad { NativeProfileLoads.cancel(load) }
        if let handle = request.handle { request.release(handle) }
        return request
    }

    private static func finish(_ token: UInt, status: Int, url: String? = nil, mime: String = "", body: String = "") {
        guard let request = remove(token) else { return }
        request.completion(status, url ?? request.url, mime, body)
    }

    private static let received: Reply = { context, status, url, mime, body, count in
        guard let context else { return }
        let token = UInt(bitPattern: context)
        let finalURL = url.map { String(cString: $0) }
        let contentType = mime.map { String(cString: $0) } ?? ""
        let text = body.flatMap { bytes -> String? in
            guard (0...(64 * 1024 * 1024)).contains(count) else { return nil }
            return String(bytes: UnsafeBufferPointer(start: bytes, count: count), encoding: .utf8)
        } ?? ""
        DispatchQueue.main.async { finish(token, status: Int(status), url: finalURL, mime: contentType, body: text) }
    }
}
