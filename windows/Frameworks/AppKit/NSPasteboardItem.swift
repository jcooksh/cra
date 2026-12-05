#if os(Windows)
import Foundation
import UniformTypeIdentifiers

public protocol NSPasteboardWriting {
    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType]
    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any?
}

public final class NSPasteboardItem: NSObject, NSPasteboardWriting {
    var values: [NSPasteboard.PasteboardType: Data] = [:]

    public override init() { super.init() }

    init(values: [NSPasteboard.PasteboardType: Data]) {
        self.values = values
        super.init()
    }

    public var types: [NSPasteboard.PasteboardType] {
        values.keys.sorted { $0.rawValue < $1.rawValue }
    }

    @discardableResult public func setData(_ data: Data, forType type: NSPasteboard.PasteboardType) -> Bool {
        guard !type.rawValue.isEmpty else { return false }
        values[type] = data
        return true
    }

    public func data(forType type: NSPasteboard.PasteboardType) -> Data? { values[type] }

    @discardableResult public func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool {
        setData(Data(string.utf8), forType: type)
    }

    public func string(forType type: NSPasteboard.PasteboardType) -> String? {
        data(forType: type).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { types }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { data(forType: type) }

    var url: URL? {
        for type in [NSPasteboard.PasteboardType.fileURL, .URL] {
            guard let text = string(forType: type),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  let url = URL(string: text), url.scheme != nil, type != .fileURL || url.isFileURL else { continue }
            return url
        }
        return nil
    }

    var image: NSImage? {
        for type in [NSPasteboard.PasteboardType.png, .tiff, .windowsDIBV5, .windowsDIB] {
            guard let data = data(forType: type) else { continue }
            let encoded = type == .windowsDIB || type == .windowsDIBV5 ? WindowsClipboardBitmap.file(from: data) : data
            if let encoded, let image = NSImage(data: encoded) { return image }
        }
        return nil
    }
}

extension NSURL: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        isFileURL ? [.fileURL] : [.URL]
    }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        guard type == (isFileURL ? .fileURL : .URL) else { return nil }
        return absoluteString
    }
}

extension NSString: NSPasteboardWriting {
    public func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.string] }

    public func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .string ? self as String : nil
    }
}

public extension NSPasteboard {
    struct ReadingOptionKey: Hashable {
        public let rawValue: String
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let urlReadingFileURLsOnly = Self("NSPasteboardURLReadingFileURLsOnlyKey")
        public static let urlReadingContentsConformToTypes = Self("NSPasteboardURLReadingContentsConformToTypesKey")
    }

    func readObjects(forClasses classes: [AnyClass], options: [ReadingOptionKey: Any]? = nil) -> [Any]? {
        guard let items = pasteboardItems else { return nil }
        return items.compactMap { Self.readObject(from: $0, forClasses: classes, options: options) }
    }

    internal static func readObject(from item: NSPasteboardItem, forClasses classes: [AnyClass],
                                    options: [ReadingOptionKey: Any]?) -> Any? {
        let fileOnly = options?[.urlReadingFileURLsOnly] as? Bool ?? false
        let identifiers = options?[.urlReadingContentsConformToTypes] as? [String] ?? []
        for type in classes {
            if type == NSURL.self, let url = item.url, !fileOnly || url.isFileURL {
                if !identifiers.isEmpty {
                    // Inferring from a local file URL's extension avoids probing a clipboard URL over the network.
                    guard url.isFileURL, let contentType = UTType(filenameExtension: url.pathExtension),
                          identifiers.contains(where: { id in contentType.conforms(to: UTType(exportedAs: id)) })
                    else { continue }
                }
                return url as NSURL
            }
            if type == NSImage.self, let image = item.image { return image }
            if type == NSString.self, let text = item.string(forType: .string) { return text as NSString }
            if type == NSPasteboardItem.self { return item }
        }
        return nil
    }
}
#endif
