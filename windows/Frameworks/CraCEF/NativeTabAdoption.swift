#if os(Windows)
import Foundation
import WinSDK

@MainActor
private enum HostedTabAdoption {
    typealias Callback = @convention(c) (OpaquePointer?, OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<UInt16>?, Int32, Int32, Int32) -> Int32
    typealias Configure = @convention(c) (Callback?) -> Int32
    typealias Handler = (String, String?, Bool, CraBrowser?) -> CraBrowser?

    static var extensionTab: Handler?
    static var stray: Handler?
    static var sourceProfile: String?
    static var startupTabFilter: ((String, String) -> Bool)?
    static var startupTabFilterDeadline: TimeInterval = 0

    @discardableResult
    static func apply() -> Bool {
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraConfigureHostedTabAdoption") else { return false }
        let configure = unsafeBitCast(address, to: Configure.self)
        return configure(extensionTab != nil || stray != nil ? dispatch : nil) == 1
    }

    private static let dispatch: Callback = { page, opener, nativeURL, nativeFolder, offTheRecord, background, route in
        guard let page, let nativeURL, let nativeFolder else { return 0 }
        return MainActor.assumeIsolated {
            guard !NativeHostedPages.stopping, let api = NativeHostedPages.api, sourceProfile == nil else { return 0 }
            let folder = String(decodingCString: nativeFolder, as: UTF16.self)
            let incognito = offTheRecord != 0
            let url = String(cString: nativeURL)
            // A launch-time extension page can arrive through any route if
            // Chromium attached a tab-strip opener. Keep deliberate openings
            // and all off-the-record tabs out of startup de-duplication.
            if !incognito, ProcessInfo.processInfo.systemUptime < startupTabFilterDeadline,
               !HostedTabAdoption.hadRecentUserInput(), startupTabFilter?(url, folder) == true { return 0 }
            let opener = opener.flatMap { handle in NativeHostedPages.running.values.first { $0.ownsNativePage(handle) } }
            sourceProfile = folder
            defer { sourceProfile = nil }
            let browser: CraBrowser?
            switch route {
            case 0:
                guard let opener else { return 0 }
                browser = opener.delegate?.browser(opener, popupHostForURL: url, inBackground: background != 0)
            case 1:
                browser = extensionTab?(url, incognito ? nil : folder, background != 0, opener)
            case 2:
                browser = stray?(url, incognito ? nil : folder, background != 0, opener)
            default:
                return 0
            }
            guard let browser, browser.adoptNativePage(page, api: api, originalFolder: folder, incognito: incognito) else { return 0 }
            return 1
        }
    }

    private static func hadRecentUserInput() -> Bool {
        var foregroundProcess: DWORD = 0
        _ = GetWindowThreadProcessId(GetForegroundWindow(), &foregroundProcess)
        guard foregroundProcess == GetCurrentProcessId() else { return false }
        var last = LASTINPUTINFO()
        last.cbSize = UINT(MemoryLayout<LASTINPUTINFO>.size)
        guard GetLastInputInfo(&last) else { return true }
        return GetTickCount() &- last.dwTime < 1500
    }
}

extension CraCEFRuntime {
    /// The Windows extension host can open setup tabs after the main window loads.
    public static func setStartupTabFilter(_ filter: @escaping (String, String) -> Bool) {
        HostedTabAdoption.startupTabFilter = filter
        HostedTabAdoption.startupTabFilterDeadline = ProcessInfo.processInfo.systemUptime + 60
    }

    public static func startupPageIdentity(_ url: String) -> String? {
        guard var parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty else { return nil }
        switch scheme {
        case "chrome-extension":
            // A setup page often appends its internal route after adoption.
            parts.fragment = nil
            return parts.string
        case "http", "https":
            return url
        default:
            return nil
        }
    }

    /// The actual Chromium profile of the page currently being adopted, including
    /// the original regular profile behind an off-the-record request.
    public static var adoptingProfileFolder: String? { HostedTabAdoption.sourceProfile }

    @discardableResult
    public static func setExtensionTabHandler(_ callback: ((String, String?, Bool, CraBrowser?) -> CraBrowser?)?) -> Bool {
        HostedTabAdoption.extensionTab = callback
        return HostedTabAdoption.apply()
    }

    @discardableResult
    public static func setStrayPageHandler(_ callback: ((String, String?, Bool, CraBrowser?) -> CraBrowser?)?) -> Bool {
        HostedTabAdoption.stray = callback
        return HostedTabAdoption.apply()
    }

    static func applyHostedTabAdoption() { HostedTabAdoption.apply() }

    static func stopHostedTabAdoption() {
        HostedTabAdoption.extensionTab = nil
        HostedTabAdoption.stray = nil
        HostedTabAdoption.startupTabFilter = nil
        HostedTabAdoption.apply()
    }
}
#endif
