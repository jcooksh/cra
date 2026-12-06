import Foundation
#if os(Windows)
import CraFileAssociations
#endif

/// File types consumed by Cra's original document classification and picker APIs.
public struct UTType: Hashable, Sendable {
    public let identifier: String
    private let extensions: [String]
    private let mimeTypes: [String]
    private let parent: String?

    public var preferredFilenameExtension: String? { extensions.first }
    public var preferredMIMEType: String? { mimeTypes.first }

    /// Filename extensions exposed to native file pickers, including known subtypes.
    public var filenameExtensions: [String] {
        guard self != .data else { return [] }
        let known = Self.types.filter { $0 != self && $0.conforms(to: self) }.flatMap(\.extensions)
        return extensions + known
    }

    private init(_ identifier: String, _ parent: UTType? = nil,
                 extensions: [String] = [], mimeTypes: [String] = []) {
        self.identifier = identifier
        self.parent = parent?.identifier
        self.extensions = extensions
        self.mimeTypes = mimeTypes
    }

    public init(exportedAs identifier: String) {
        self.init(identifier, .data)
    }

    public init?(filenameExtension: String) {
        guard let tag = Self.normalizedExtension(filenameExtension) else { return nil }
        if let known = Self.byExtension[tag] {
            self = known
            return
        }
        let registryKey = "." + tag
        let mime = Self.association(registryKey, "Content Type").flatMap(Self.normalizedMIME)
        let category = Self.association(registryKey, "PerceivedType").flatMap(Self.perceivedType)
        if let mime, let known = Self.byMIME[mime], known != .data {
            self = known
            return
        }
        guard mime != nil || category != nil else { return nil }
        self.init("org.cra.windows.extension." + tag, category ?? .data,
                  extensions: [tag], mimeTypes: mime.map { [$0] } ?? [])
    }

    public init?(mimeType: String) {
        guard let tag = Self.normalizedMIME(mimeType) else { return nil }
        if let known = Self.byMIME[tag] {
            self = known
            return
        }
        let registeredExtension = Self.association("MIME\\Database\\Content Type\\" + tag, "Extension")
            .flatMap(Self.normalizedExtension)
        if let registeredExtension,
           let registered = UTType(filenameExtension: registeredExtension),
           registered.mimeTypes.contains(tag) {
            self = registered
            return
        }
        // A valid MIME type is evidence even when it has no local mapping. Keep
        // it generic so a misleading URL suffix cannot override the browser.
        let topLevelLength = tag.prefix(while: { $0 != "/" }).utf8.count
        let identifier = "org.cra.windows.mime.\(topLevelLength)." + tag.replacingOccurrences(of: "/", with: ".")
        self.init(identifier,
                  .data, mimeTypes: [tag])
    }

    public init?(fileURL: URL) {
        guard fileURL.isFileURL,
              let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) else { return nil }
        if values.isDirectory == true {
            self = .folder
        } else if values.isRegularFile == true {
            self.init(filenameExtension: fileURL.pathExtension)
        } else {
            return nil
        }
    }

    public func conforms(to type: UTType) -> Bool {
        var current: UTType? = self
        while let candidate = current {
            if candidate == type { return true }
            current = candidate.parent.flatMap { Self.byIdentifier[$0] }
        }
        return false
    }

    public static func == (lhs: UTType, rhs: UTType) -> Bool {
        lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }

    private static func normalizedExtension(_ value: String) -> String? {
        let tag = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suffix = tag.hasPrefix(".") ? String(tag.dropFirst()) : tag
        guard !suffix.isEmpty, suffix.utf8.count <= 255,
              suffix.utf8.allSatisfy({ isAlphanumeric($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return suffix
    }

    private static func normalizedMIME(_ value: String) -> String? {
        let tag = value.prefix(while: { $0 != ";" }).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = tag.split(separator: "/", omittingEmptySubsequences: false)
        let punctuation = "!#$&^_.+-".utf8
        guard parts.count == 2, parts.allSatisfy({ part in
            part.utf8.count <= 127 && part.utf8.first.map(isAlphanumeric) == true &&
                part.utf8.allSatisfy { isAlphanumeric($0) || punctuation.contains($0) }
        }) else { return nil }
        return tag
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (97...122).contains(byte) || (48...57).contains(byte)
    }

    private static func association(_ key: String, _ name: String) -> String? {
        #if os(Windows)
        let capacity: UInt32 = 256
        var value = [UInt16](repeating: 0, count: Int(capacity))
        guard craReadFileAssociation(Array(key.utf16) + [0], Array(name.utf16) + [0], &value, capacity) else {
            return nil
        }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF16.self)
        #else
        return nil
        #endif
    }

    private static func perceivedType(_ value: String) -> UTType? {
        switch value.lowercased() {
        case "image": return .image
        case "video": return .movie
        case "audio": return .audio
        case "compressed": return .archive
        default: return nil
        }
    }

    public static let item = UTType("public.item")
    public static let content = UTType("public.content")
    public static let data = UTType("public.data", .item, mimeTypes: ["application/octet-stream"])
    public static let text = UTType("public.text", .data)
    public static let plainText = UTType("public.plain-text", .text, extensions: ["txt", "text"], mimeTypes: ["text/plain"])
    public static let utf8PlainText = UTType("public.utf8-plain-text", .plainText)
    public static let json = UTType("public.json", .text, extensions: ["json"], mimeTypes: ["application/json"])
    public static let url = UTType("public.url", .data)
    public static let fileURL = UTType("public.file-url", .url)
    public static let image = UTType("public.image", .data)
    public static let movie = UTType("public.movie", .data)
    public static let audio = UTType("public.audio", .data)
    public static let archive = UTType("public.archive", .data)
    public static let diskImage = UTType("public.disk-image", .archive)
    public static let folder = UTType("public.folder", .item)
    public static let zip = UTType("public.zip-archive", .archive, extensions: ["zip"],
                                   mimeTypes: ["application/zip", "application/x-zip-compressed"])
    public static let pdf = UTType("com.adobe.pdf", .data, extensions: ["pdf"], mimeTypes: ["application/pdf"])
    public static let html = UTType("public.html", .text, extensions: ["html", "htm", "shtml", "shtm"], mimeTypes: ["text/html"])
    public static let commaSeparatedText = UTType("public.comma-separated-values-text", .plainText, extensions: ["csv"],
                                                  mimeTypes: ["text/csv", "text/comma-separated-values"])
    public static let png = UTType("public.png", .image, extensions: ["png"], mimeTypes: ["image/png"])
    public static let svg = UTType("public.svg-image", .image, extensions: ["svg", "svgz"], mimeTypes: ["image/svg+xml"])
    public static let jpeg = UTType("public.jpeg", .image, extensions: ["jpeg", "jpg", "jpe"], mimeTypes: ["image/jpeg", "image/jpg"])
    public static let heic = UTType("public.heic", .image, extensions: ["heic"], mimeTypes: ["image/heic"])

    private static let types: [UTType] = [
        .item, .content, .data, .text, .plainText, .utf8PlainText, .json, .url, .fileURL,
        .image, .movie, .audio, .archive, .diskImage, .folder, .zip, .pdf, .html, .commaSeparatedText, .png, .svg, .jpeg, .heic,
        UTType("public.avif", .image, extensions: ["avif"], mimeTypes: ["image/avif"]),
        UTType("com.microsoft.bmp", .image, extensions: ["bmp", "dib"], mimeTypes: ["image/bmp"]),
        UTType("com.compuserve.gif", .image, extensions: ["gif"], mimeTypes: ["image/gif"]),
        UTType("public.heif", .image, extensions: ["heif", "hif"], mimeTypes: ["image/heif"]),
        UTType("com.microsoft.ico", .image, extensions: ["ico"], mimeTypes: ["image/vnd.microsoft.icon", "image/x-icon"]),
        UTType("public.jpeg-xl", .image, extensions: ["jxl"], mimeTypes: ["image/jxl"]),
        UTType("com.adobe.photoshop-image", .image, extensions: ["psd"], mimeTypes: ["image/vnd.adobe.photoshop"]),
        UTType("public.tiff", .image, extensions: ["tiff", "tif"], mimeTypes: ["image/tiff"]),
        UTType("org.webmproject.webp", .image, extensions: ["webp"], mimeTypes: ["image/webp"]),
        UTType("public.mpeg-4", .movie, extensions: ["mp4", "mpg4"], mimeTypes: ["video/mp4", "video/mp4v-es"]),
        UTType("public.avi", .movie, extensions: ["avi", "vfw"], mimeTypes: ["video/avi", "video/x-msvideo"]),
        UTType("com.apple.m4v-video", .movie, extensions: ["m4v"], mimeTypes: ["video/x-m4v"]),
        UTType("org.matroska.mkv", .movie, extensions: ["mkv"], mimeTypes: ["video/x-matroska"]),
        UTType("com.apple.quicktime-movie", .movie, extensions: ["mov", "qt"], mimeTypes: ["video/quicktime"]),
        UTType("public.mpeg", .movie, extensions: ["mpg", "mpeg"], mimeTypes: ["video/mpeg"]),
        UTType("org.xiph.ogg-video", .movie, extensions: ["ogv"], mimeTypes: ["video/ogg"]),
        UTType("org.webmproject.webm", .movie, extensions: ["webm"], mimeTypes: ["video/webm"]),
        UTType("com.microsoft.windows-media-wmv", .movie, extensions: ["wmv"], mimeTypes: ["video/x-ms-wmv"]),
        UTType("public.aac-audio", .audio, extensions: ["aac"], mimeTypes: ["audio/aac"]),
        UTType("public.aiff-audio", .audio, extensions: ["aiff", "aif"], mimeTypes: ["audio/aiff", "audio/x-aiff"]),
        UTType("org.xiph.flac", .audio, extensions: ["flac"], mimeTypes: ["audio/flac"]),
        UTType("com.apple.m4a-audio", .audio, extensions: ["m4a"], mimeTypes: ["audio/x-m4a", "audio/mp4"]),
        UTType("public.mp3", .audio, extensions: ["mp3", "mpga"], mimeTypes: ["audio/mpeg", "audio/mp3"]),
        UTType("org.xiph.ogg-audio", .audio, extensions: ["ogg", "oga", "opus"], mimeTypes: ["audio/ogg", "audio/opus"]),
        UTType("com.microsoft.waveform-audio", .audio, extensions: ["wav", "wave", "bwf"], mimeTypes: ["audio/vnd.wave", "audio/wav", "audio/x-wav"]),
        UTType("com.microsoft.windows-media-wma", .audio, extensions: ["wma"], mimeTypes: ["audio/x-ms-wma"]),
        UTType("org.7-zip.7-zip-archive", .archive, extensions: ["7z"], mimeTypes: ["application/x-7z-compressed"]),
        UTType("public.bzip2-archive", .archive, extensions: ["bz2", "bz"], mimeTypes: ["application/x-bzip2"]),
        UTType("org.gnu.gnu-zip-archive", .archive, extensions: ["gz", "gzip"], mimeTypes: ["application/gzip", "application/x-gzip"]),
        UTType("com.rarlab.rar-archive", .archive, extensions: ["rar"], mimeTypes: ["application/x-rar", "application/vnd.rar"]),
        UTType("public.tar-archive", .archive, extensions: ["tar"], mimeTypes: ["application/x-tar"]),
        UTType("org.gnu.gnu-zip-tar-archive", .archive, extensions: ["tgz"]),
        UTType("org.tukaani.xz-archive", .archive, extensions: ["xz"], mimeTypes: ["application/x-xz"]),
        UTType("com.apple.disk-image-udif", .diskImage, extensions: ["dmg", "img"], mimeTypes: ["application/x-apple-diskimage"]),
        UTType("public.iso-image", .diskImage, extensions: ["iso"], mimeTypes: ["application/x-iso9660-image"]),
        UTType("org.chromium.extension", .data, extensions: ["crx"], mimeTypes: ["application/x-chrome-extension"]),
        UTType("public.xhtml", .text, extensions: ["xhtml", "xht"], mimeTypes: ["application/xhtml+xml"]),
    ]

    private static let byIdentifier = Dictionary(uniqueKeysWithValues: types.map { ($0.identifier, $0) })
    private static let byExtension = Dictionary(uniqueKeysWithValues: types.flatMap { type in type.extensions.map { ($0, type) } })
    private static let byMIME = Dictionary(uniqueKeysWithValues: types.flatMap { type in type.mimeTypes.map { ($0, type) } })
}
