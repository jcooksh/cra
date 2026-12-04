import Foundation

/// An image backed by a local resource file or a supported system glyph.
public final class NSImage {
    public let sourceURL: URL?
    public let systemSymbolName: String?
    public let accessibilityDescription: String?

    public init?(contentsOf url: URL) {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        sourceURL = url
        systemSymbolName = nil
        accessibilityDescription = nil
    }

    public init?(systemSymbolName: String, accessibilityDescription: String?) {
        guard systemSymbolName == "xmark" else { return nil }
        sourceURL = nil
        self.systemSymbolName = systemSymbolName
        self.accessibilityDescription = accessibilityDescription
    }
}
