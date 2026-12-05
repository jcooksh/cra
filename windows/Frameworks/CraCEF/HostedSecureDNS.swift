#if os(Windows)
import Foundation
import WinSDK

extension CraCEFRuntime {
    private typealias VisitDNS = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, Int) -> Void
    private typealias ReadDNS = @convention(c) (Int32, UnsafeMutableRawPointer?, VisitDNS) -> Int32
    private typealias DNSChanged = @convention(c) () -> Void
    private typealias ObserveDNS = @convention(c) (DNSChanged?) -> Void
    private static var secureDNSChanged: (() -> Void)?
    private static let notifyDNS: DNSChanged = {
        MainActor.assumeIsolated { CraCEFRuntime.secureDNSChanged?() }
    }

    private static func readDNS(templates: Bool) -> String? {
        guard !NativeHostedPages.stopping, let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraVisitHostedSecureDNS") else { return nil }
        var value: String?
        let ok = withUnsafeMutablePointer(to: &value) { output in
            unsafeBitCast(address, to: ReadDNS.self)(templates ? 1 : 0, output) { output, text, length in
                guard let output, let text, length >= 0 else { return }
                let bytes = UnsafeRawBufferPointer(start: text, count: length)
                output.assumingMemoryBound(to: String?.self).pointee = String(bytes: bytes, encoding: .utf8)
            }
        }
        return ok != 0 ? value : nil
    }

    public static func secureDNSMode() -> String? { readDNS(templates: false) }
    public static func secureDNSTemplates() -> String? { readDNS(templates: true) }

    public static func secureDNSIsManaged() -> Bool {
        typealias Managed = @convention(c) () -> Int32
        guard !NativeHostedPages.stopping, let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraHostedSecureDNSManaged") else { return false }
        return unsafeBitCast(address, to: Managed.self)() != 0
    }

    @discardableResult
    public static func setSecureDNSMode(_ mode: String, templates: String) -> Bool {
        typealias SetDNS = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32
        guard !mode.utf8.contains(0), !templates.utf8.contains(0), !NativeHostedPages.stopping,
              let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraSetHostedSecureDNS") else { return false }
        return unsafeBitCast(address, to: SetDNS.self)(mode, templates) != 0
    }

    public static func setSecureDNSChangeHandler(_ handler: (() -> Void)?) {
        secureDNSChanged = handler
        observeHostedDNS()
    }

    static func observeHostedDNS() {
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraObserveHostedSecureDNS") else { return }
        unsafeBitCast(address, to: ObserveDNS.self)(secureDNSChanged != nil && !NativeHostedPages.stopping ? notifyDNS : nil)
    }
}
#endif
