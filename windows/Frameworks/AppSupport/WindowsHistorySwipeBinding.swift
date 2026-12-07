#if os(Windows) || CRA_TEST_WINDOWS_HISTORY_SWIPE
#if os(Windows)
import WinSDK
#endif

@MainActor
final class WindowsHistorySwipeBinding {
    typealias NativeCallback = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    typealias NativeSetter = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, NativeCallback?) -> Int32

    private struct Registration {
        weak var binding: WindowsHistorySwipeBinding?
    }

    private static var registrations: [UInt: Registration] = [:]
    private static var nextToken: UInt = 0

    private let token: UInt
    private let webContents: UnsafeMutableRawPointer
    private let setHandler: NativeSetter
    private weak var pageView: AnyObject?
    private let close: (AnyObject) -> (() -> Void)?

    init?(webContents: UnsafeMutableRawPointer, setHandler: NativeSetter, pageView: AnyObject,
          close: @escaping (AnyObject) -> (() -> Void)?) {
        guard !Self.registrations.values.contains(where: { $0.binding?.webContents == webContents }) else { return nil }
        Self.nextToken += 1
        token = Self.nextToken
        self.webContents = webContents
        self.setHandler = setHandler
        self.pageView = pageView
        self.close = close

        // The C callback gets an opaque lookup token, never a Swift object address.
        Self.registrations[token] = Registration(binding: self)
        guard setHandler(webContents, UnsafeMutableRawPointer(bitPattern: token), Self.callback) != 0 else {
            Self.registrations.removeValue(forKey: token)
            return nil
        }
    }

    #if os(Windows)
    static func setter(in engineModule: HMODULE) -> NativeSetter? {
        guard let symbol = GetProcAddress(engineModule, "CraSetHistorySwipeHandler") else { return nil }
        return unsafeBitCast(symbol, to: NativeSetter.self)
    }
    #endif

    /// Unregister on Chromium's UI thread while the WebContents is live.
    @discardableResult
    func unbind() -> Bool {
        guard Self.registrations[token] != nil else { return true }
        guard setHandler(webContents, nil, nil) != 0 else { return false }
        Self.registrations.removeValue(forKey: token)
        return true
    }

    /// Chromium already removed its callback along with the WebContents.
    func pageDidDestroy() {
        Self.registrations.removeValue(forKey: token)
    }

    deinit {
        // The native page may already have died. Dropping the binding only
        // invalidates the Swift lookup and never calls into the borrowed page.
        let token = token
        Task { @MainActor in
            WindowsHistorySwipeBinding.registrations.removeValue(forKey: token)
        }
    }

    static func binding(where containsPageView: (AnyObject) -> Bool) -> WindowsHistorySwipeBinding? {
        registrations.values.lazy.compactMap(\.binding).first {
            $0.pageView.map(containsPageView) ?? false
        }
    }

    func handle(perform: Bool) -> Bool {
        guard Self.registrations[token] != nil, let pageView, let close = close(pageView) else { return false }
        if perform { close() }
        return true
    }

    private static let callback: NativeCallback = { cookie, perform in
        guard let cookie, perform == 0 || perform == 1 else { return 0 }
        let token = UInt(bitPattern: cookie)
        return MainActor.assumeIsolated {
            registrations[token]?.binding?.handle(perform: perform == 1) == true ? 1 : 0
        }
    }
}
#endif
