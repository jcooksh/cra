import CraWindowsBrowserEntry
import WinSDK

extension CraCEFRuntime {
    /// Accepts the app's profile only if Chromium selected the same directory.
    /// The engine applies locale and logging after validating its raw arguments.
    public static func initialize(withCachePath cachePath: String, userAgentProduct: String, logPath: String,
                                  locale: String?, useChromeStyle: Bool, useMockKeychain: Bool) -> Bool {
        // Windows Chromium owns the profile's OS encryption and Cra's host owns
        // the UI. Non-default CEF product/style or Mac keychain requests need a
        // matching engine implementation before they can be accepted.
        guard userAgentProduct.isEmpty, !useChromeStyle, !useMockKeychain,
              let engine = CraWindowsBrowserHost.chromeModule,
              let configure = GetProcAddress(engine, "CraConfigureHostedStartup"),
              let version = hostedChromiumVersion(engine), !version.isEmpty else { return false }
        let paths = [cachePath, logPath, locale ?? ""].map { Array($0.utf16) }
        guard paths.allSatisfy({ !$0.contains(0) }) else { return false }
        let configureStartup = unsafeBitCast(configure, to: CraConfigureHostedStartupFn.self)
        return configureStartup(paths[0] + [0], paths[1] + [0], paths[2] + [0]) == 1
    }

    // The patched engine embeds Chromium directly. Original About and
    // Diagnostics append a CEF version only for a CEF-based application.
    public static func cefVersion() -> String { "" }
    public static func chromeHosting() -> Bool { false }

    public static func chromiumVersion() -> String {
        CraWindowsBrowserHost.chromeModule.flatMap(hostedChromiumVersion) ?? testedEngineVersion ?? ""
    }

    public static func endIncognitoSession() {
        NativeHostedPages.api?.endIncognitoSession?()
    }

    public static func hasHostedMediaPlayback() -> Bool {
        guard let engine = CraWindowsBrowserHost.chromeModule,
              let symbol = GetProcAddress(engine, "CraHostedMediaIsPlaying") else { return true }
        let playback = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
        return playback() != 0
    }

    private static func hostedChromiumVersion(_ engine: HMODULE) -> String? {
        guard let symbol = GetProcAddress(engine, "CraHostedChromiumVersion") else { return nil }
        let readVersion = unsafeBitCast(symbol, to: CraHostedChromiumVersionFn.self)
        return readVersion().flatMap { String(validatingCString: $0) }
    }
}
