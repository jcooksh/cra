#if os(Windows)
import Foundation
import WinSDK

enum WindowsClipboardFiles {
    private static let headerSize = 20

    static func encode(_ urls: [URL]) -> Data? {
        guard !urls.isEmpty else { return nil }
        var paths = [UInt16]()
        for url in urls {
            guard let path = windowsPath(url) else { return nil }
            paths.append(contentsOf: path.utf16)
            paths.append(0)
        }
        paths.append(0)
        var header = Data()
        header.appendLittleEndian(UInt32(headerSize))
        for field: UInt32 in [0, 0, 0, 1] { header.appendLittleEndian(field) }
        header.append(paths.withUnsafeBytes { Data($0) })
        return header
    }

    static func decode(_ data: Data) -> [URL] {
        guard data.count >= headerSize else { return [] }
        let offset = Int(data.unsigned32(at: 0))
        guard offset >= headerSize, offset < data.count else { return [] }
        let payload = data.dropFirst(offset)
        let units: [UInt16]
        if data.unsigned32(at: 16) != 0 {
            guard offset % 2 == 0 else { return [] }
            units = payload.withUnsafeBytes { bytes in
                (0..<(bytes.count / 2)).map {
                    UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self))
                }
            }
        } else {
            units = payload.withUnsafeBytes { bytes in
                guard let count = Int32(exactly: bytes.count), let base = bytes.bindMemory(to: CChar.self).baseAddress else { return [] }
                let length = MultiByteToWideChar(UINT(CP_ACP), 0, base, count, nil, 0)
                guard length > 0 else { return [] }
                var wide = [UInt16](repeating: 0, count: Int(length))
                return MultiByteToWideChar(UINT(CP_ACP), 0, base, count, &wide, length) == length ? wide : []
            }
        }
        var urls: [URL] = []
        var start = units.startIndex
        for end in units.indices where units[end] == 0 {
            if end == start { return urls }
            let path = String(decoding: units[start..<end], as: UTF16.self)
            guard isAbsolute(path) else { return [] }
            if path.hasPrefix("\\\\") {
                let parts = path.dropFirst(2).split(separator: "\\", maxSplits: 1)
                guard parts.count == 2 else { return [] }
                var components = URLComponents()
                components.scheme = "file"
                components.host = String(parts[0])
                components.path = "/" + parts[1].replacingOccurrences(of: "\\", with: "/")
                guard let url = components.url else { return [] }
                urls.append(url)
            } else {
                urls.append(URL(fileURLWithPath: path))
            }
            start = end + 1
        }
        return []
    }

    private static func windowsPath(_ url: URL) -> String? {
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

    private static func isAbsolute(_ path: String) -> Bool {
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
