import Foundation
import UniformTypeIdentifiers

/// App-side UTType resolution; Core receives only the classification. No remote resource lookup.
enum AskOnPageDocument {
    /// The page's address and type, without its text, for `mimeType`.
    static let probe = "(() => ({url: document.URL.slice(0, 8192), contentType: (document.contentType || '').slice(0, 128)}))()"

    /// The type `probe` read, when the page still had that address.
    static func mimeType(_ result: String?, url: String) -> String? {
        guard let result, result.utf8.count <= 20_000,
              let data = result.data(using: .utf8),
              let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              response["exceptionDetails"] == nil,
              let value = (response["result"] as? [String: Any])?["value"] as? [String: Any],
              value["url"] as? String == url,
              let mime = value["contentType"] as? String, !mime.isEmpty, mime.utf8.count <= 128 else { return nil }
        return mime
    }

    static func kind(url: URL, mimeType: String? = nil) -> AskOnPagePolicy.DocumentKind {
        let mime = mimeType?.split(separator: ";", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Real document MIME takes priority over a misleading filename when that evidence is available.
        let type = mime.flatMap { UTType(mimeType: $0) }
            ?? localContentType(url)
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return .unknown }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) { return .movie }
        if type.conforms(to: .html) { return .html }
        return .other
    }

    private static func localContentType(_ url: URL) -> UTType? {
        guard url.isFileURL else { return nil }
        #if os(Windows)
        return UTType(fileURL: url)
        #else
        return try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        #endif
    }
}
