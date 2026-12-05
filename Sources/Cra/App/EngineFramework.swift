import Foundation
#if os(Windows)
import WinSDK
#endif

/// The Chromium framework in Cra.app/Contents/Frameworks, whichever engine Cra is built on: CEF's ("Chromium
/// Embedded Framework") or Chrome's own with Cra's branding ("Cra Framework", docs/chromium-engine.md).
enum EngineFramework {
    #if os(Windows)
    // CraHost loads chrome.dll before entering Swift. Resolve the loaded
    // module itself, including in Velopack's current installation directory.
    static let binaryURL: URL? = {
        guard let module = GetModuleHandleW(Array("chrome.dll".utf16) + [0]) else { return nil }
        var buffer = [WCHAR](repeating: 0, count: 32_768)
        let capacity = DWORD(buffer.count)
        let count = GetModuleFileNameW(module, &buffer, capacity)
        guard count > 0, count < capacity else { return nil }
        return URL(fileURLWithPath: String(decoding: buffer.prefix(Int(count)), as: UTF16.self))
    }()
    static let isChromiumEngine = binaryURL != nil

    static var localizations: [String] {
        guard let dir = binaryURL?.deletingLastPathComponent().appendingPathComponent("locales"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        return files.filter {
            $0.pathExtension.lowercased() == "pak" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }
    #else
    static let names = ["Cra Framework", "Chromium Embedded Framework"]

    /// The framework bundle.
    static var bundleURL: URL? {
        guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        return names.lazy.map { frameworks.appendingPathComponent("\($0).framework") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Built on Chrome's own framework (the engine), not on CEF.
    static let isChromiumEngine: Bool = bundleURL?.deletingPathExtension().lastPathComponent == names[0]

    /// The framework's binary.
    static var binaryURL: URL? {
        guard let bundle = bundleURL else { return nil }
        return bundle.appendingPathComponent(bundle.deletingPathExtension().lastPathComponent)
    }

    static var localizations: [String] { bundleURL.flatMap { Bundle(url: $0) }?.localizations ?? [] }
    #endif
}
