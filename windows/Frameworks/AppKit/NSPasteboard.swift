#if os(Windows)
import Foundation
import WinSDK
import WinHost

/// The public board interoperates with Win32. Named boards used by Cra's Find
/// command and scenarios share their values between callers in this process.
public final class NSPasteboard {
    public struct Name: Hashable {
        public let rawValue: String
        public init(_ value: String) { rawValue = value }
        private typealias Item = [PasteboardType: Data]
    private typealias EncodedItems = [[String: Data]]
    private static let itemFormatName = "Cra.PasteboardItems.v1"
    private static let maximumBytes = 256 * 1024 * 1024

    public static let general = Self("NSGeneralPboard")
        public static let find = Self("NSFindPboard")
    }

    public struct PasteboardType: Hashable {
        public let rawValue: String
        public init(_ value: String) { rawValue = value }
        public static let string = Self("public.utf8-plain-text")
        public static let URL = Self("public.url")
        public static let fileURL = Self("public.file-url")
        public static let urlName = Self("public.url-name")
        public static let png = Self("public.png")
        public static let tiff = Self("public.tiff")
        public static let rtfd = Self("com.apple.flat-rtfd")

        static let windowsDIB = Self("org.cra.win32.dib")
        static let windowsDIBV5 = Self("org.cra.win32.dibv5")

        fileprivate var rawNative: Bool {
            self == .png || self == .tiff || self == .windowsDIB || self == .windowsDIBV5
        }

        fileprivate var unicode: Bool { self == .string || self == .URL }
        fileprivate var format: UINT {
            switch self {
            case .string: return UINT(CF_UNICODETEXT)
            case .tiff: return UINT(CF_TIFF)
            case .windowsDIB: return UINT(CF_DIB)
            case .windowsDIBV5: return UINT(CF_DIBV5)
            case .URL: return RegisterClipboardFormatW(Array("UniformResourceLocatorW".utf16) + [0])
            case .png: return RegisterClipboardFormatW(Array("PNG".utf16) + [0])
            default:
                let name = ("Cra." + rawValue).utf16
                guard !rawValue.isEmpty, name.count <= 255, !name.contains(0) else { return 0 }
                return RegisterClipboardFormatW(Array(name) + [0])
            }
        }
    }

    private final class NamedBoard {
        var items: [Item] = []
        var changes = 0
    }

    private typealias Item = [PasteboardType: Data]
    private typealias EncodedItems = [[String: Data]]
    private static let itemFormatName = "Cra.PasteboardItems.v1"
    private static let maximumBytes = 256 * 1024 * 1024

    public static let general = NSPasteboard(name: .general)
    private static let lock = NSLock()
    private static var boards: [Name: NamedBoard] = [:]
    private let board: NamedBoard?
    private let name: Name

    public init(name: Name) {
        self.name = name
        if name == .general {
            board = nil
        } else {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            let named = Self.boards[name] ?? NamedBoard()
            Self.boards[name] = named
            board = named
        }
    }

    /// An OLE IDataObject supplies this board. It never updates the system
    /// clipboard or publishes a named board that other drags could overwrite.
    init(dragData object: UnsafeMutableRawPointer) {
        name = Name("NSDragPboard")
        let storage = NamedBoard()
        board = storage
        storage.items = Self.readDragItems(object)
    }

    static func dragBoard(_ writers: [any NSPasteboardWriting]) -> NSPasteboard? {
        let pasteboard = NSPasteboard(dragItems: [])
        let items = pasteboard.items(from: writers)
        guard !items.isEmpty, items.allSatisfy({ !$0.isEmpty }) else { return nil }
        return NSPasteboard(dragItems: items)
    }

    private init(dragItems: [Item]) {
        name = Name("NSDragPboard")
        let storage = NamedBoard()
        storage.items = dragItems
        board = storage
    }

    func publicDragFormats() -> [(UINT, Data)] {
        guard let board else { return [] }
        Self.lock.lock()
        let items = board.items
        Self.lock.unlock()

        var formats: [UINT: Data] = [:]
        for item in items {
            for (type, data) in item where type.unicode || type.rawNative {
                let format = type.format
                if format != 0, formats[format] == nil { formats[format] = Self.nativeBytes(data, for: type) }
            }
        }
        let paths = items.compactMap { $0[.fileURL] }
        let files = paths.compactMap { String(data: $0, encoding: .utf8).flatMap(URL.init(string:)) }
        if files.count == paths.count, !files.isEmpty { formats[UINT(CF_HDROP)] = WindowsClipboardFiles.encode(files) }
        return formats.sorted { rankFormat($0.key) < rankFormat($1.key) }.map { ($0.key, $0.value) }
    }

    public var changeCount: Int {
        guard let board else { return Int(GetClipboardSequenceNumber()) }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return board.changes
    }

    @discardableResult public func clearContents() -> Int {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            board.items.removeAll()
            board.changes += 1
            return board.changes
        }
        withClipboard { _ = EmptyClipboard() }
        return changeCount
    }

    @discardableResult public func declareTypes(_ types: [PasteboardType], owner: Any?) -> Int {
        clearContents()
    }

    public func releaseGlobally() {
        guard let board else { return }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if Self.boards[name] === board { Self.boards.removeValue(forKey: name) }
        board.items.removeAll()
        board.changes += 1
    }

    public var types: [PasteboardType]? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            let types = Set(board.items.flatMap(\.keys))
            return types.isEmpty ? nil : types.sorted { $0.rawValue < $1.rawValue }
        }
        return withClipboard {
            let types = nativeTypes()
            return types.isEmpty ? nil : types
        } ?? nil
    }

    public var pasteboardItems: [NSPasteboardItem]? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return board.items.isEmpty ? nil : board.items.map(NSPasteboardItem.init(values:))
        }
        return withClipboard {
            let items = readEnvelope() ?? readNativeItems()
            return items.isEmpty ? nil : items.map(NSPasteboardItem.init(values:))
        } ?? nil
    }

    private func items(from objects: [any NSPasteboardWriting]) -> [Item] {
        objects.map { object in
            object.writableTypes(for: self).reduce(into: Item()) { item, type in
                switch object.pasteboardPropertyList(forType: type) {
                case let data as Data: item[type] = data
                case let text as String: item[type] = Data(text.utf8)
                default: break
                }
            }
        }
    }

    @discardableResult public func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool {
        let items = items(from: objects)
        guard !items.isEmpty, items.allSatisfy({ !$0.isEmpty }) else { return false }
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            board.items = items
            board.changes += 1
            return true
        }

        let marker = Self.itemFormat
        guard marker != 0, let encoded = Self.encode(items) else { return false }
        var formats = [marker: encoded]
        for item in items {
            for (type, data) in item {
                let format = type.format
                guard format != 0, format != marker, let native = Self.nativeBytes(data, for: type) else {
                    return false
                }
                if formats[format] == nil { formats[format] = native }
            }
        }
        let fileData = items.compactMap { $0[.fileURL] }
        let files = fileData.compactMap { String(data: $0, encoding: .utf8).flatMap(URL.init(string:)) }
        guard files.count == fileData.count else { return false }
        if !files.isEmpty {
            guard let paths = WindowsClipboardFiles.encode(files) else { return false }
            formats[UINT(CF_HDROP)] = paths
        }

        var payloads: [(UINT, HGLOBAL)] = []
        for (format, bytes) in formats {
            guard let memory = Self.allocate(bytes) else {
                for (_, handle) in payloads { GlobalFree(handle) }
                return false
            }
            payloads.append((format, memory))
        }
        var transferred = Set<UINT>()
        defer { for (format, handle) in payloads where !transferred.contains(format) { GlobalFree(handle) } }
        return withClipboard {
            guard EmptyClipboard() else { return false }
            // Publish public Windows representatives before the private item list.
            for (format, handle) in payloads.sorted(by: { rankFormat($0.0) < rankFormat($1.0) }) {
                guard SetClipboardData(format, handle) != nil else { return false }
                transferred.insert(format)
            }
            return true
        } ?? false
    }

    public func availableType(from types: [PasteboardType]) -> PasteboardType? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return types.first { type in board.items.contains { $0[type] != nil } }
        }
        return types.first { type in
            let format = type.format
            return (format != 0 && IsClipboardFormatAvailable(format)) ||
                   (type == .fileURL && IsClipboardFormatAvailable(UINT(CF_HDROP)))
        }
    }

    @discardableResult public func setString(_ value: String, forType type: PasteboardType) -> Bool {
        setData(Data(value.utf8), forType: type)
    }

    public func string(forType type: PasteboardType) -> String? {
        data(forType: type).flatMap { String(data: $0, encoding: .utf8) }
    }

    @discardableResult public func setData(_ value: Data, forType type: PasteboardType) -> Bool {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            Self.set(value, type: type, in: &board.items)
            board.changes += 1
            return true
        }
        let format = type.format
        guard format != 0, format != Self.itemFormat, let bytes = Self.nativeBytes(value, for: type),
              let memory = Self.allocate(bytes) else { return false }
        var transferred = false
        defer { if !transferred { GlobalFree(memory) } }
        return withClipboard {
            var replacement: HGLOBAL?
            if var items = readEnvelope() {
                Self.set(value, type: type, in: &items)
                guard let encoded = Self.encode(items), let handle = Self.allocate(encoded) else { return false }
                replacement = handle
            }
            transferred = SetClipboardData(format, memory) != nil
            if let replacement, !transferred || SetClipboardData(Self.itemFormat, replacement) == nil {
                GlobalFree(replacement)
                return false
            }
            return transferred
        } ?? false
    }

    public func data(forType type: PasteboardType) -> Data? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return board.items.lazy.compactMap { $0[type] }.first
        }
        return withClipboard {
            if let data = readNative(type) { return data }
            if type == .fileURL { return nativeFileURLs().first.map { Data($0.absoluteString.utf8) } }
            return nil
        } ?? nil
    }

    private func rankFormat(_ format: UINT) -> Int {
        if format == Self.itemFormat { return 2 }
        return format == UINT(CF_DIB) || format == UINT(CF_DIBV5) ? 1 : 0
    }

    private static var itemFormat: UINT { RegisterClipboardFormatW(Array(itemFormatName.utf16) + [0]) }

    private static func set(_ data: Data, type: PasteboardType, in items: inout [Item]) {
        if items.isEmpty { items.append([type: data]) }
        else { items[items.firstIndex { $0[type] != nil } ?? 0][type] = data }
    }

    private static func encode(_ items: [Item]) -> Data? {
        let strings = items.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        guard let bytes = try? coder.encode(strings), bytes.count <= maximumBytes - 8 else { return nil }
        return withLengthPrefix(bytes)
    }

    // These helpers are called only with the clipboard open.
    private func readEnvelope() -> [Item]? {
        guard let memory = readBytes(Self.itemFormat) else { return nil }
        return Self.decodeEnvelope(memory, read: readNative)
    }

    private static func decodeEnvelope(_ memory: Data, read: (PasteboardType) -> Data?) -> [Item]? {
        guard let bytes = withoutLengthPrefix(memory),
              let stored = try? PropertyListDecoder().decode(EncodedItems.self, from: bytes) else { return nil }
        let items = stored.map { Dictionary(uniqueKeysWithValues: $0.map { (PasteboardType($0.key), $0.value) }) }
        var checked = Set<PasteboardType>()
        for item in items {
            for (type, expected) in item where checked.insert(type).inserted {
                guard let current = read(type),
                      current == expected || (type.rawNative && current.starts(with: expected) &&
                          current.dropFirst(expected.count).allSatisfy({ $0 == 0 })) else { return nil }
            }
        }
        return items
    }

    private func readNativeItems() -> [Item] {
        let common = nativeTypes().reduce(into: Item()) { item, type in item[type] = readNative(type) }
        return Self.groupFiles(nativeFileURLs(), common: common)
    }

    private static func groupFiles(_ urls: [URL], common: Item) -> [Item] {
        var files: [Item] = urls.map { [.fileURL: Data($0.absoluteString.utf8)] }
        if !common.isEmpty {
            if files.isEmpty { files.append(common) }
            else { files[0].merge(common) { file, _ in file } }
        }
        return files
    }

    private static func readDragItems(_ object: UnsafeMutableRawPointer) -> [Item] {
        let unicodeURL = PasteboardType.URL.format
        let ansiURL = RegisterClipboardFormatW(Array("UniformResourceLocator".utf16) + [0])
        var offered: [UINT] = []
        withUnsafeMutablePointer(to: &offered) { formats in
            craVisitDropFormats(object, formats) { context, format in
                context?.assumingMemoryBound(to: [UINT].self).pointee.append(format)
            }
        }
        // Some sources implement GetData for standard types but cannot
        // enumerate. Prefer Unicode and identity-bearing formats over images.
        let formats = [unicodeURL, ansiURL, UINT(CF_UNICODETEXT), UINT(CF_TEXT), UINT(CF_HDROP),
                       itemFormat] + offered
        var read = Set<UINT>()
        var remaining: UInt32 = 32 * 1024 * 1024
        var common = Item()
        var urls: [URL] = []
        var envelope: Data?
        for format in formats where format != 0 && read.insert(format).inserted && remaining > 0 {
            let isANSI = format == ansiURL || format == UINT(CF_TEXT)
            let type = isANSI ? (format == ansiURL ? PasteboardType.URL : .string) : nativeType(format)
            guard type != nil || format == itemFormat else { continue }
            if let type, common[type] != nil { continue }
            var bytes: Data?
            let received = withUnsafeMutablePointer(to: &bytes) { output in
                craReadDropData(object, format, remaining, output) { context, data, length in
                    guard let context, let data else { return }
                    context.assumingMemoryBound(to: Data?.self).pointee = Data(bytes: data, count: Int(length))
                }
            }
            guard received != 0, let bytes else { continue }
            remaining -= UInt32(bytes.count)
            if format == UINT(CF_HDROP) {
                urls = WindowsClipboardFiles.decode(bytes)
            } else if format == itemFormat {
                envelope = bytes
            } else if let type {
                common[type] = isANSI ? decodeANSIText(bytes) : decodeNative(bytes, for: type)
            }
        }
        if let envelope, let items = decodeEnvelope(envelope, read: { common[$0] }) { return items }
        return groupFiles(urls, common: common)
    }

    private static func decodeANSIText(_ bytes: Data) -> Data? {
        bytes.withUnsafeBytes {
            let chars = $0.bindMemory(to: CChar.self)
            guard let base = chars.baseAddress, let end = chars.firstIndex(of: 0) else { return nil }
            if end == 0 { return Data() }
            let length = MultiByteToWideChar(UINT(CP_ACP), 0, base, Int32(end), nil, 0)
            guard length > 0 else { return nil }
            var text = [UInt16](repeating: 0, count: Int(length))
            guard MultiByteToWideChar(UINT(CP_ACP), 0, base, Int32(end), &text, length) == length else { return nil }
            return Data(String(decoding: text, as: UTF16.self).utf8)
        }
    }

    private func nativeFileURLs() -> [URL] {
        readBytes(UINT(CF_HDROP)).map(WindowsClipboardFiles.decode) ?? []
    }

    private func nativeTypes() -> [PasteboardType] {
        var found: [PasteboardType] = []
        var format: UINT = 0
        while true {
            format = EnumClipboardFormats(format)
            if format == 0 { return found }
            if let type = Self.nativeType(format), !found.contains(type) { found.append(type) }
        }
    }

    private static func nativeType(_ format: UINT) -> PasteboardType? {
        switch format {
        case UINT(CF_UNICODETEXT): return .string
        case UINT(CF_TIFF): return .tiff
        case UINT(CF_HDROP): return .fileURL
        case UINT(CF_DIB): return .windowsDIB
        case UINT(CF_DIBV5): return .windowsDIBV5
        default:
            var name = [WCHAR](repeating: 0, count: 256)
            let count = GetClipboardFormatNameW(format, &name, Int32(name.count))
            let registered = String(decoding: name.prefix(Int(count)), as: UTF16.self)
            switch registered {
            case "PNG": return .png
            case "UniformResourceLocatorW": return .URL
            default:
                guard registered.hasPrefix("Cra."), registered != Self.itemFormatName else { return nil }
                return PasteboardType(String(registered.dropFirst(4)))
            }
        }
    }

    private static func nativeBytes(_ data: Data, for type: PasteboardType) -> Data? {
        guard data.count <= maximumBytes else { return nil }
        if type.unicode {
            guard let text = String(data: data, encoding: .utf8), !text.utf16.contains(0) else { return nil }
            return (Array(text.utf16) + [0]).withUnsafeBytes { Data($0) }
        }
        if type.rawNative { return data }
        return withLengthPrefix(data)
    }

    private static func withLengthPrefix(_ data: Data) -> Data {
        var bytes = Data()
        bytes.appendLittleEndian(UInt64(data.count))
        bytes.append(data)
        return bytes
    }

    private static func withoutLengthPrefix(_ bytes: Data) -> Data? {
        guard bytes.count >= 8 else { return nil }
        let size = bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard size <= UInt64(bytes.count - 8) else { return nil }
        return Data(bytes.dropFirst(8).prefix(Int(size)))
    }

    private static func allocate(_ data: Data) -> HGLOBAL? {
        guard data.count <= maximumBytes,
              let memory = GlobalAlloc(UINT(GMEM_MOVEABLE | GMEM_ZEROINIT), SIZE_T(max(1, data.count))) else { return nil }
        guard let destination = GlobalLock(memory) else {
            GlobalFree(memory)
            return nil
        }
        data.copyBytes(to: destination.assumingMemoryBound(to: UInt8.self), count: data.count)
        GlobalUnlock(memory)
        return memory
    }

    private func readNative(_ type: PasteboardType) -> Data? {
        readBytes(type.format).flatMap { Self.decodeNative($0, for: type) }
    }

    private static func decodeNative(_ bytes: Data, for type: PasteboardType) -> Data? {
        if type.unicode {
            return bytes.withUnsafeBytes { raw in
                let units = raw.bindMemory(to: UInt16.self)
                guard let end = units.firstIndex(of: 0) else { return nil }
                return Data(String(decoding: units[..<end], as: UTF16.self).utf8)
            }
        }
        if type.rawNative { return bytes }
        return withoutLengthPrefix(bytes)
    }

    private func readBytes(_ format: UINT) -> Data? {
        guard format != 0, let memory = GetClipboardData(format),
              let count = Int(exactly: GlobalSize(memory)), count > 0,
              count <= Self.maximumBytes, let source = GlobalLock(memory) else { return nil }
        defer { GlobalUnlock(memory) }
        return Data(bytes: source, count: count)
    }

    @discardableResult private func withClipboard<T>(_ perform: () -> T) -> T? {
        // EmptyClipboard with a null HWND leaves Windows without a clipboard
        // owner, and a subsequent SetClipboardData fails. Keep one real
        // message-only owner for the lifetime of this thread.
        let key = "dk.kildahl.cra.clipboard-window"
        let dictionary = Thread.current.threadDictionary
        let window: HWND
        if let address = dictionary[key] as? UInt, let handle = HWND(bitPattern: address) {
            window = handle
        } else {
            guard let handle = CreateWindowExW(0, Array("STATIC".utf16) + [0], nil, 0, 0, 0, 0, 0,
                                               HWND(bitPattern: -3), nil, nil, nil) else { return nil }
            dictionary[key] = UInt(bitPattern: handle)
            window = handle
        }
        guard OpenClipboard(window) else { return nil }
        defer { CloseClipboard() }
        return perform()
    }
}
#endif
