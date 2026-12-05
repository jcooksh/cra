#if os(Windows)
import Dispatch
import WinSDK

extension CraCEFRuntime {
    private typealias SetAppearance = @convention(c) (Int32) -> Int32
    private typealias GetAppearance = @convention(c) () -> Int32
    private typealias AppearanceChanged = @convention(c) (Int32) -> Void
    private typealias ObserveAppearance = @convention(c) (AppearanceChanged?) -> Void

    private static var requestedWebsiteAppearance: Int?
    private static var websiteAppearanceChanged: ((Int) -> Void)?

    public static func setWebsiteAppearance(_ mode: Int) {
        guard (0...2).contains(mode) else { return }
        requestedWebsiteAppearance = mode
        applyHostedWebsiteAppearance()
    }

    public static func websiteAppearance() -> Int {
        if let module = websiteAppearanceModule,
           let address = GetProcAddress(module, "CraGetHostedWebsiteAppearance") {
            let live = Int(unsafeBitCast(address, to: GetAppearance.self)())
            if (0...2).contains(live) { return live }
        }
        return requestedWebsiteAppearance ?? 0
    }

    public static func setWebsiteAppearanceChangeHandler(_ handler: ((Int) -> Void)?) {
        websiteAppearanceChanged = handler
        observeHostedWebsiteAppearance()
    }

    static func applyHostedWebsiteAppearance() {
        guard let requestedWebsiteAppearance, let module = websiteAppearanceModule,
              let address = GetProcAddress(module, "CraSetHostedWebsiteAppearance") else { return }
        _ = unsafeBitCast(address, to: SetAppearance.self)(Int32(requestedWebsiteAppearance))
    }

    static func observeHostedWebsiteAppearance() {
        guard let module = websiteAppearanceModule,
              let address = GetProcAddress(module, "CraObserveHostedWebsiteAppearance") else { return }
        unsafeBitCast(address, to: ObserveAppearance.self)(websiteAppearanceChanged == nil ? nil : websiteChanged)
    }

    private static var websiteAppearanceModule: HMODULE? {
        guard !NativeHostedPages.stopping else { return nil }
        return NativeHostedPages.api?.module
    }

    private static let websiteChanged: AppearanceChanged = { mode in
        DispatchQueue.main.async {
            guard !NativeHostedPages.stopping, websiteAppearance() == Int(mode) else { return }
            requestedWebsiteAppearance = Int(mode)
            websiteAppearanceChanged?(Int(mode))
        }
    }
}
#endif
