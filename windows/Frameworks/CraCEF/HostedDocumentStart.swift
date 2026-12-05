#if os(Windows)
import WinSDK

extension CraCEFRuntime {
    @MainActor
    public static func setHostedDocumentStartScript(_ script: String, world: String) {
        typealias Configure = @convention(c) (UnsafePointer<CChar>?, Int) -> Int32
        guard world == "cra", let module = CraWindowsBrowserHost.chromeModule,
              let symbol = GetProcAddress(module, "CraConfigureHostedDocumentStart") else { return }
        let configure = unsafeBitCast(symbol, to: Configure.self)
        let bytes = Array(script.utf8)
        _ = bytes.withUnsafeBytes { raw in
            configure(raw.bindMemory(to: CChar.self).baseAddress, raw.count)
        }
    }
}
#endif
