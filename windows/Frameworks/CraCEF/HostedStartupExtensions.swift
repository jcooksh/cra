import CraWindowsBrowserEntry
import Foundation
import WinSDK

extension CraCEFRuntime {
    /// Registers Cra's ordered, profile-scoped folders with the hosted Chromium instance.
    public static func setExtensionPaths(_ paths: [String], profiles: String?) {
        guard let engine = CraWindowsBrowserHost.chromeModule,
              let symbol = GetProcAddress(engine, "CraConfigureHostedExtensions") else {
            if !paths.isEmpty { NSLog("Cra: Chromium startup extensions unavailable") }
            return
        }
        let configure = unsafeBitCast(symbol, to: CraConfigureHostedExtensionsFn.self)
        let scopes = profiles?.components(separatedBy: ",") ?? Array(repeating: "*", count: paths.count)
        guard paths.count == scopes.count, (paths + scopes).allSatisfy({ !$0.utf16.contains(0) }) else {
            _ = configure(nil, 0)
            NSLog("Cra: invalid Chromium startup extension paths or profile scopes")
            return
        }
        guard !paths.isEmpty else { _ = configure(nil, 0); return }

        // The engine copies the path and scope strings before the buffer is released.
        var strings: [UInt16] = []
        var offsets: [(path: Int, scope: Int)] = []
        for (path, scope) in zip(paths, scopes) {
            let pathStart = strings.count
            strings.append(contentsOf: path.utf16)
            strings.append(0)
            let scopeStart = strings.count
            strings.append(contentsOf: scope.utf16)
            strings.append(0)
            offsets.append((pathStart, scopeStart))
        }
        let accepted = strings.withUnsafeBufferPointer { bytes in
            guard let base = bytes.baseAddress else { return false }
            let specs = offsets.map { offset in
                CraHostedExtensionSpec(path: base + offset.path, scope: base + offset.scope)
            }
            return configure(specs, specs.count) == 1
        }
        if !accepted { NSLog("Cra: Chromium rejected startup extension folders or profile scopes") }
    }
}
