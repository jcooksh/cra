#if os(Windows)
import Dispatch
import Foundation
import WinSDK

extension CraCEFRuntime {
    private typealias VisitPreference = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int) -> Void
    private typealias ReadPreference = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>?, UnsafeMutableRawPointer?, VisitPreference) -> Int32
    private typealias UpdatePreference = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32

    static func withPreferenceProfile<T>(_ path: String?, fallback: T,
                                                  perform: (HMODULE, UnsafePointer<UInt16>?) -> T) -> T {
        guard !NativeHostedPages.stopping, let api = NativeHostedPages.api else { return fallback }
        guard let path else { return perform(api.module, nil) }
        guard let leaf = NativeProfileFolder.leaf(for: path, under: api.root) else { return fallback }
        return (Array(leaf.utf16) + [0]).withUnsafeBufferPointer { perform(api.module, $0.baseAddress) }
    }

    public static var supportsLinkHandlers: Bool {
        guard !NativeHostedPages.stopping, let module = NativeHostedPages.api?.module else { return false }
        return GetProcAddress(module, "CraVisitHostedLinkHandlers") != nil
            && GetProcAddress(module, "CraRemoveHostedLinkHandler") != nil
    }

    public static func linkHandlers(forProfile path: String?) -> [[String: Any]] {
        typealias Visit = @convention(c) (UnsafePointer<UInt16>?, UnsafeMutableRawPointer?, VisitPreference) -> Void
        return withPreferenceProfile(path, fallback: []) { module, folder in
            guard let address = GetProcAddress(module, "CraVisitHostedLinkHandlers") else { return [] }
            var rows: [[String: Any]] = []
            withUnsafeMutablePointer(to: &rows) { output in
                unsafeBitCast(address, to: Visit.self)(folder, output) { context, bytes, count in
                    guard let context, let bytes, count > 0 else { return }
                    context.assumingMemoryBound(to: [[String: Any]].self).pointee =
                        (try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: count))) as? [[String: Any]] ?? []
                }
            }
            return rows
        }
    }

    public static func removeLinkHandler(_ scheme: String, url: String, blocked: Bool, profilePath path: String?) -> Bool {
        guard !scheme.isEmpty, !url.isEmpty, !scheme.utf8.contains(0), !url.utf8.contains(0) else { return false }
        typealias Remove = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32) -> Int32
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraRemoveHostedLinkHandler") else { return false }
            return unsafeBitCast(address, to: Remove.self)(folder, scheme, url, blocked ? 1 : 0) != 0
        }
    }

    private typealias HistoryCompletion = ([[String: Any]]) -> Void
    private typealias SearchHistory = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>, Int32,
                                                      UnsafeMutableRawPointer?, VisitPreference) -> Void
    private static var nextSearchID: UInt = 0
    private static var pendingHistory: [UInt: HistoryCompletion] = [:]

    public static func searchHistory(_ text: String, profilePath path: String?, maxCount: Int,
                                     completion: @escaping ([[String: Any]]) -> Void) {
        guard !text.isEmpty, !text.utf8.contains(0), maxCount > 0 else { completion([]); return }
        let accepted = withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraSearchHostedHistory") else { return false }
            nextSearchID += 1
            let id = nextSearchID
            pendingHistory[id] = completion
            unsafeBitCast(address, to: SearchHistory.self)(folder, text, Int32(clamping: maxCount),
                                                            UnsafeMutableRawPointer(bitPattern: id), historyReply)
            return true
        }
        if !accepted { completion([]) }
    }

    private static let historyReply: VisitPreference = { context, bytes, count in
        MainActor.assumeIsolated {
            guard let context, let done = pendingHistory.removeValue(forKey: UInt(bitPattern: context)) else { return }
            guard let bytes, count > 0,
                  let rows = (try? JSONSerialization.jsonObject(with: Data(bytes: bytes, count: count))) as? [[String: Any]] else {
                done([])
                return
            }
            done(rows)
        }
    }

    static func finishPendingHistorySearches() {
        let completions = pendingHistory
        pendingHistory.removeAll()
        for done in completions.values { done([]) }
    }

    @discardableResult public static func deleteHistoryURL(_ url: String, profilePath path: String?) -> Bool {
        guard !url.isEmpty, !url.utf8.contains(0) else { return false }
        typealias Delete = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>?) -> Int32
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraDeleteHostedHistoryURL") else { return false }
            return url.withCString { unsafeBitCast(address, to: Delete.self)(folder, $0) == 1 }
        }
    }

    public static func loadState(ofProfile path: String?) -> Int {
        typealias LoadState = @convention(c) (UnsafePointer<UInt16>?) -> Int32
        return withPreferenceProfile(path, fallback: 0) { module, folder in
            guard let address = GetProcAddress(module, "CraHostedProfileLoadState") else { return 0 }
            return Int(unsafeBitCast(address, to: LoadState.self)(folder))
        }
    }

    private typealias ProfileAdded = @convention(c) (UnsafePointer<UInt16>?) -> Void
    private typealias ObserveProfiles = @convention(c) (ProfileAdded?) -> Void
    private static var profileLoaded: ((String) -> Void)?
    private static let profileAdded: ProfileAdded = { path in
        guard let path else { return }
        let pathString = String(decodingCString: path, as: UTF16.self)
        DispatchQueue.main.async {
            if !NativeHostedPages.stopping { profileLoaded?(pathString) }
        }
    }

    public static func setProfileLoadedHandler(_ handler: ((String) -> Void)?) {
        profileLoaded = handler
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraObserveHostedProfiles") else { return }
        unsafeBitCast(address, to: ObserveProfiles.self)(handler == nil ? nil : profileAdded)
    }

    static func startProfileNotificationsIfRequested() {
        if let profileLoaded { setProfileLoadedHandler(profileLoaded) }
    }

    private typealias ExtensionSettingsChanged = @convention(c) () -> Void
    private typealias ObserveExtensionSettings = @convention(c) (ExtensionSettingsChanged?) -> Void
    private static var extensionSettingsChanged: (() -> Void)?

    public static func extensionSettings(forProfile path: String?) -> String? {
        preference("extensions.settings", forProfile: path)
    }

    public static func setExtensionSettingsChangeHandler(_ handler: (() -> Void)?) {
        extensionSettingsChanged = handler
        observeHostedExtensionSettings()
    }

    static func observeHostedExtensionSettings() {
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraObserveHostedExtensionSettings") else { return }
        unsafeBitCast(address, to: ObserveExtensionSettings.self)(
            extensionSettingsChanged == nil ? nil : extensionSettingsDidChange)
    }

    private static let extensionSettingsDidChange: ExtensionSettingsChanged = {
        MainActor.assumeIsolated {
            guard !NativeHostedPages.stopping else { return }
            extensionSettingsChanged?()
        }
    }

    public static func setExtensionEnabled(_ id: String, enabled: Bool, profilePath path: String?) -> Bool {
        guard isHostedExtensionID(id) else { return false }
        typealias SetEnabled = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>, Int, Int32) -> Int32
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraSetHostedExtensionEnabled") else { return false }
            return id.withCString {
                unsafeBitCast(address, to: SetEnabled.self)(folder, $0, id.utf8.count, enabled ? 1 : 0) == 1
            }
        }
    }

    public static func uninstallExtension(_ id: String, profilePath path: String?) -> Bool {
        guard isHostedExtensionID(id) else { return false }
        typealias Uninstall = @convention(c) (UnsafePointer<UInt16>?, UnsafePointer<CChar>?, Int) -> Int32
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraUninstallHostedExtension") else { return false }
            return id.withCString {
                unsafeBitCast(address, to: Uninstall.self)(folder, $0, id.utf8.count) == 1
            }
        }
    }

    static func isHostedExtensionID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (97...112).contains($0) }
    }

    private static var httpsFirst: Bool?
    private static var fingerprinting: Bool?

    public static func setHttpsOnlyModeEnabled(_ enabled: Bool) {
        httpsFirst = enabled
        applyHostedPrivacySettings()
    }

    public static func setFingerprintingProtectionEnabled(_ enabled: Bool) {
        fingerprinting = enabled
        applyHostedPrivacySettings()
    }

    static func applyHostedPrivacySettings() {
        guard httpsFirst != nil || fingerprinting != nil, !NativeHostedPages.stopping,
              let module = NativeHostedPages.api?.module,
              let symbol = GetProcAddress(module, "CraSetHostedPrivacySettings") else { return }
        typealias Apply = @convention(c) (Int32, Int32) -> Int32
        _ = unsafeBitCast(symbol, to: Apply.self)(httpsFirst.map { $0 ? 1 : 0 } ?? -1,
                                                   fingerprinting.map { $0 ? 1 : 0 } ?? -1)
    }

    nonisolated public static func preference(_ name: String, forProfile path: String?) -> String? {
        guard Thread.isMainThread, !name.utf8.contains(0) else { return nil }
        return MainActor.assumeIsolated {
            withPreferenceProfile(path, fallback: nil) { module, folder in
                guard let address = GetProcAddress(module, "CraVisitHostedProfilePreference") else { return nil }
                let read = unsafeBitCast(address, to: ReadPreference.self)
                var result: String?
                let ok = withUnsafeMutablePointer(to: &result) { destination in
                    read(folder, name, destination) { context, text, count in
                        guard let context, let text, count >= 0 else { return }
                        let bytes = UnsafeRawBufferPointer(start: text, count: count)
                        context.assumingMemoryBound(to: String?.self).pointee = String(bytes: bytes, encoding: .utf8)
                    }
                }
                return ok == 1 ? result : nil
            }
        }
    }

    @discardableResult nonisolated public static func setPreference(_ name: String, json: String, forProfile path: String?) -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { updatePreference(name, json: json, path: path) }
    }

    @discardableResult nonisolated public static func resetPreference(_ name: String, forProfile path: String?) -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated { updatePreference(name, json: nil, path: path) }
    }

    private static func updatePreference(_ name: String, json: String?, path: String?) -> Bool {
        guard !name.utf8.contains(0), json?.utf8.contains(0) != true else { return false }
        return withPreferenceProfile(path, fallback: false) { module, folder in
            guard let address = GetProcAddress(module, "CraUpdateHostedProfilePreference") else { return false }
            let update = unsafeBitCast(address, to: UpdatePreference.self)
            guard let json else { return update(folder, name, nil) == 1 }
            return json.withCString { update(folder, name, $0) == 1 }
        }
    }
}
#endif
