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
