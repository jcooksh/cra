import Foundation

/// App arguments from Cra.exe. Chromium's native switches follow a separate
/// path so that opening a web link cannot add switches or select another profile.
struct WindowsLaunchArguments {
    static let environmentKey = "CRA_WINDOWS_APP_ARGUMENTS"

    let commandLine: [String]
    let webURLs: [URL]

    static func project(_ arguments: [String]) throws -> String {
        String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
    }

    init?(programName: String, projection: String?) {
        let arguments: [String]
        if let projection {
            guard let decoded = try? JSONDecoder().decode([String].self, from: Data(projection.utf8)) else { return nil }
            arguments = decoded
        } else {
            arguments = []
        }

        commandLine = [programName] + arguments
        // Mode arguments remain available to the existing startup code. Their
        // operands are not web links. An explicit -- ends option processing.
        let boundary = arguments.firstIndex(of: "--") ?? arguments.endIndex
        let first = arguments[..<boundary].filter { $0 != "--disable-software-updater" }
        guard !first.contains(where: { $0.hasPrefix("-") }) else {
            webURLs = []
            return
        }
        let trailing = boundary == arguments.endIndex ? [] : Array(arguments[arguments.index(after: boundary)...])
        webURLs = (first + trailing).compactMap(Self.webURL)
    }

    private static func webURL(_ value: String) -> URL? {
        guard !value.contains("\\"),
              !value.unicodeScalars.contains(where: { $0.properties.isWhitespace || CharacterSet.controlCharacters.contains($0) }),
              let parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        return parts.url
    }
}
