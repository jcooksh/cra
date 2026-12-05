#if os(Windows)
import Foundation

enum WindowsFilePath {
    static func nativePath(_ url: URL) -> String? {
        guard url.isFileURL else { return nil }
        var path = url.path.replacingOccurrences(of: "/", with: "\\")
        if let host = url.host, !host.isEmpty, host != "localhost" {
            guard !host.contains("\\") else { return nil }
            path = "\\\\" + host + (path.hasPrefix("\\") ? "" : "\\") + path
        } else if path.hasPrefix("\\"), !path.hasPrefix("\\\\"),
                  path.dropFirst().dropFirst().first == ":" {
            path.removeFirst()
        }
        return isAbsolute(path) ? path : nil
    }

    static func isAbsolute(_ path: String) -> Bool {
        guard !path.utf16.contains(0) else { return false }
        if path.hasPrefix("\\\\") {
            return !path.hasPrefix("\\\\.\\") && !path.hasPrefix("\\\\?\\") &&
                path.dropFirst(2).split(separator: "\\").count >= 2
        }
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && ((65...90).contains(prefix[0]) || (97...122).contains(prefix[0])) &&
               prefix[1] == 58 && prefix[2] == 92
    }
}
#endif
