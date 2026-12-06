#if os(Windows)
import Foundation
import WinHost

public extension NSWorkspace {
    /// Where Win32 stores these known folders for the current user, including redirected folders.
    static func windowsAppDataDirectory(roaming: Bool) -> URL? {
        var path = [UInt16](repeating: 0, count: 32768)
        let capacity = UInt32(path.count)
        guard craBrowserAppDataDirectory(roaming ? 1 : 0, &path, capacity) != 0 else { return nil }
        return URL(fileURLWithPath: String(decodingCString: path, as: UTF16.self), isDirectory: true)
    }

    /// Finds the Windows counterpart of a browser bundle identifier used by the shared importer.
    func urlForApplication(withBundleIdentifier identifier: String) -> URL? {
        urlsForApplications(withBundleIdentifier: identifier).first
    }

    func urlsForApplications(withBundleIdentifier identifier: String) -> [URL] {
        guard let browser = WindowsRegisteredBrowsers.browsers[identifier.lowercased()] else { return [] }
        return WindowsRegisteredBrowsers.urls(for: browser)
    }
}

private enum WindowsRegisteredBrowsers {
    struct Browser {
        let names: [String]
        let isOperaGX: Bool?
        let appExecutionAliases: [String]
        let chromium: Bool?

        init(_ names: [String], operaGX: Bool? = nil, aliases: [String] = [], chromium: Bool? = nil) {
            self.names = names
            isOperaGX = operaGX
            appExecutionAliases = aliases
            self.chromium = chromium
        }

        func matches(_ registration: Registration) -> Bool {
            let name = registration.url.lastPathComponent.lowercased()
            if let isOperaGX {
                guard ["opera.exe", "operagx.exe", "launcher.exe"].contains(name) else { return false }
                let identity = registration.identity.lowercased().replacingOccurrences(of: " ", with: "")
                let path = registration.url.path.lowercased().replacingOccurrences(of: " ", with: "")
                let gx = identity.contains("operagx") || path.contains("operagx")
                return gx == isOperaGX && (name != "launcher.exe" || identity.contains("opera") || path.contains("opera"))
            }
            guard names.contains(name) else { return false }
            if name == "chrome.exe", let chromium {
                // Chromium also ships chrome.exe. Use its registered identity or own installation folder.
                let isChromium = registration.identity.localizedCaseInsensitiveContains("chromium") ||
                    registration.url.pathComponents.contains { $0.caseInsensitiveCompare("Chromium") == .orderedSame }
                return chromium == isChromium
            }
            return true
        }
    }

    struct Registration {
        let identity: String
        let url: URL
    }

    static let browsers: [String: Browser] = [
        "company.thebrowser.browser": Browser(["arc.exe"], aliases: ["Arc.exe"]),
        "company.thebrowser.dia": Browser(["dia.exe"], aliases: ["Dia.exe"]),
        "com.google.chrome": Browser(["chrome.exe"], chromium: false),
        "com.brave.browser": Browser(["brave.exe"]),
        "com.microsoft.edgemac": Browser(["msedge.exe"]),
        "com.operasoftware.opera": Browser(["opera.exe"], operaGX: false),
        "com.operasoftware.operagx": Browser(["operagx.exe"], operaGX: true),
        "com.vivaldi.vivaldi": Browser(["vivaldi.exe"]),
        "org.chromium.chromium": Browser(["chromium.exe", "chrome.exe"], chromium: true),
        "net.imput.helium": Browser(["helium.exe"]),
        "org.mozilla.firefox": Browser(["firefox.exe"]),
        "app.zen-browser.zen": Browser(["zen.exe"]),
        "dk.kildahl.cra": Browser(["cra.exe"]),
    ]

    private static let cacheLock = NSLock()
    private static var catalog: [Registration] = []
    private static var refreshAfter = -Double.infinity

    private static let append: CraRegisteredBrowserVisitor = { context, identity, executable in
        guard let context, let identity, let executable else { return }
        let value = Registration(identity: String(decodingCString: identity, as: UTF16.self),
                                 url: URL(fileURLWithPath: String(decodingCString: executable, as: UTF16.self), isDirectory: false))
        context.assumingMemoryBound(to: [Registration].self).pointee.append(value)
    }

    static func urls(for browser: Browser) -> [URL] {
        let snapshot = cacheLock.withLock {
            let now = ProcessInfo.processInfo.systemUptime
            if now >= refreshAfter {
                var next: [Registration] = []
                withUnsafeMutablePointer(to: &next) { craVisitRegisteredBrowsers(append, $0) }
                catalog = next
                refreshAfter = now + 3
            }
            return catalog
        }
        var registrations = snapshot
        withUnsafeMutablePointer(to: &registrations) { output in
            for name in browser.names {
                (Array(name.utf16) + [0]).withUnsafeBufferPointer {
                    craVisitRegisteredAppPath($0.baseAddress, append, output)
                }
            }
        }
        if let local = NSWorkspace.windowsAppDataDirectory(roaming: false) {
            let aliases = local.appendingPathComponent("Microsoft/WindowsApps", isDirectory: true)
            for name in browser.appExecutionAliases {
                let executable = aliases.appendingPathComponent(name)
                var directory: ObjCBool = false
                if FileManager.default.fileExists(atPath: executable.path, isDirectory: &directory), !directory.boolValue {
                    registrations.append(Registration(identity: name, url: executable))
                }
            }
        }
        var seen: Set<String> = []
        return registrations.filter(browser.matches).compactMap {
            guard seen.insert($0.url.standardizedFileURL.path.lowercased()).inserted else { return nil }
            return $0.url
        }
    }
}
#endif
