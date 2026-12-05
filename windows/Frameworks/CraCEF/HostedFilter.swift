import CraWindowsBrowserEntry
import Foundation
import WinSDK

extension CraCEFRuntime {
    public enum HostedFilterPublication {
        case pending
        case staged([URL])
        case failed
    }

    /// The engine decides which browser profiles receive the encoded rules.
    @MainActor public static func publishHostedFilter(revision: String, rules: Data) -> Bool {
        guard let publish = hostedFilterPublisher() else { return false }
        return revision.withCString { id in
            rules.withUnsafeBytes { bytes in
                publish(id, bytes.bindMemory(to: CChar.self).baseAddress, bytes.count) == 1
            }
        }
    }

    @MainActor @discardableResult public static func deactivateHostedFilter() -> Bool {
        hostedFilterPublisher()?(nil, nil, 0) == 1
    }

    /// Staging prepares the snapshot but says nothing about Chromium applying it.
    @MainActor public static func inspectHostedFilter(revision: String) -> HostedFilterPublication {
        guard let engine = CraWindowsBrowserHost.chromeModule,
              let symbol = GetProcAddress(engine, "CraInspectHostedFilter") else { return .failed }
        let inspect = unsafeBitCast(symbol, to: CraInspectHostedFilterFn.self)
        var directories: [URL] = []
        let result = withUnsafeMutablePointer(to: &directories) { context in
            revision.withCString { id in
                inspect(id, context, { context, path in
                    guard let context, let path else { return }
                    let directory = URL(fileURLWithPath: String(decodingCString: path, as: UTF16.self),
                                        isDirectory: true)
                    context.assumingMemoryBound(to: [URL].self).pointee.append(directory)
                })
            }
        }
        switch result {
        case 0: return .pending
        case 1: return directories.isEmpty ? .failed : .staged(directories)
        default: return .failed
        }
    }

    @MainActor private static func hostedFilterPublisher() -> CraPublishHostedFilterFn? {
        guard let engine = CraWindowsBrowserHost.chromeModule,
              let symbol = GetProcAddress(engine, "CraPublishHostedFilter") else { return nil }
        return unsafeBitCast(symbol, to: CraPublishHostedFilterFn.self)
    }
}

// BlockLists builds its domain snapshot on a background queue. Chromium's shared
// blocker accepts these setters on any thread. Hold a loader reference during
// the call so shutdown cannot unload the implementation while a publish runs.
extension CraCEFRuntime {
    nonisolated private static func withDomainBlocker(_ body: (HMODULE) -> Void) {
        var module: HMODULE?
        guard "chrome.dll".withCString(encodedAs: UTF16.self, { GetModuleHandleExW(0, $0, &module) }),
              let module else { return }
        defer { _ = FreeLibrary(module) }
        body(module)
    }

    nonisolated public static func setContentBlockingEnabled(_ enabled: Bool) {
        typealias SetEnabled = @convention(c) (Int32) -> Void
        withDomainBlocker { module in
            guard let entry = GetProcAddress(module, "CraSetDomainBlockingEnabled") else { return }
            unsafeBitCast(entry, to: SetEnabled.self)(enabled ? 1 : 0)
        }
    }

    nonisolated public static func setBlockedDomains(_ domains: [String]) {
        setDomainHosts(domains, paused: false)
    }

    nonisolated public static func setContentBlockingPausedHosts(_ hosts: [String]) {
        setDomainHosts(hosts, paused: true)
    }

    nonisolated private static func setDomainHosts(_ hosts: [String], paused: Bool) {
        typealias SetHosts = @convention(c) (Int32, UnsafePointer<UInt8>?, Int) -> Void
        withDomainBlocker { module in
            guard let entry = GetProcAddress(module, "CraSetDomainBlockingHosts") else { return }
            var bytes: [UInt8] = []
            for host in hosts {
                bytes.append(contentsOf: host.utf8.prefix { $0 != 0 })
                bytes.append(0)
            }
            bytes.withUnsafeBufferPointer { buffer in
                unsafeBitCast(entry, to: SetHosts.self)(paused ? 1 : 0, buffer.baseAddress, buffer.count)
            }
        }
    }
}
