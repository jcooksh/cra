#if os(Windows)
import Foundation
import WinSDK

/// The public board interoperates with Win32. Named boards used by Cra's Find
/// command and scenarios share their values between callers in this process.
public final class NSPasteboard {
    public struct Name: Hashable {
        public let rawValue: String
        public init(_ value: String) { rawValue = value }
        public static let general = Self("NSGeneralPboard")
        public static let find = Self("NSFindPboard")
    }

    public struct PasteboardType: Hashable {
        public let rawValue: String
        public init(_ value: String) { rawValue = value }
        public static let string = Self("public.utf8-plain-text")
        public static let URL = Self("public.url")
        public static let fileURL = Self("public.file-url")
        public static let png = Self("public.png")
        public static let tiff = Self("public.tiff")
        public static let rtfd = Self("com.apple.flat-rtfd")

        fileprivate var unicode: Bool { self == .string || self == .URL }
        fileprivate var format: UINT {
            switch self {
            case .string: return UINT(CF_UNICODETEXT)
            case .tiff: return UINT(CF_TIFF)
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
        var values: [PasteboardType: Data] = [:]
        var changes = 0
    }

    public static let general = NSPasteboard(name: .general)
    private static let lock = NSLock()
    private static var boards: [Name: NamedBoard] = [:]
    private let board: NamedBoard?

    public init(name: Name) {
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
            board.values.removeAll()
            board.changes += 1
            return board.changes
        }
        withClipboard { _ = EmptyClipboard() }
        return changeCount
    }

    @discardableResult public func declareTypes(_ types: [PasteboardType], owner: Any?) -> Int {
        clearContents()
    }

    public var types: [PasteboardType]? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return board.values.isEmpty ? nil : Array(board.values.keys)
        }
        return withClipboard { () -> [PasteboardType]? in
            var found = [PasteboardType]()
            var format: UINT = 0
            while true {
                format = EnumClipboardFormats(format)
                if format == 0 { break }
                let type: PasteboardType
                switch format {
                case UINT(CF_UNICODETEXT): type = .string
                case UINT(CF_TIFF): type = .tiff
                default:
                    var name = [WCHAR](repeating: 0, count: 256)
                    let count = GetClipboardFormatNameW(format, &name, Int32(name.count))
                    let registered = String(decoding: name.prefix(Int(count)), as: UTF16.self)
                    switch registered {
                    case "PNG": type = .png
                    case "UniformResourceLocatorW": type = .URL
                    default:
                        guard registered.hasPrefix("Cra.") else { continue }
                        type = PasteboardType(String(registered.dropFirst(4)))
                    }
                }
                found.append(type)
            }
            return found.isEmpty ? nil : found
        } ?? nil
    }

    public func availableType(from types: [PasteboardType]) -> PasteboardType? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return types.first { board.values[$0] != nil }
        }
        return types.first {
            let format = $0.format
            return format != 0 && IsClipboardFormatAvailable(format)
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
            board.values[type] = value
            board.changes += 1
            return true
        }
        let format = type.format
        guard format != 0 else { return false }
        let bytes: Data
        if type.unicode {
            guard let text = String(data: value, encoding: .utf8), !text.utf16.contains(0) else { return false }
            bytes = (Array(text.utf16) + [0]).withUnsafeBytes { Data($0) }
        } else if type == .png || type == .tiff {
            bytes = value
        } else {
            // GlobalSize can round an allocation up. Keep the logical length
            // in Cra's private formats so binary payloads round-trip exactly.
            var size = UInt64(value.count).littleEndian
            bytes = withUnsafeBytes(of: &size) { Data($0) } + value
        }
        guard let memory = GlobalAlloc(UINT(GMEM_MOVEABLE | GMEM_ZEROINIT), SIZE_T(max(1, bytes.count))) else { return false }
        guard let destination = GlobalLock(memory) else {
            GlobalFree(memory)
            return false
        }
        bytes.copyBytes(to: destination.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        GlobalUnlock(memory)
        let transferred = withClipboard { SetClipboardData(format, memory) != nil } ?? false
        if !transferred { GlobalFree(memory) }
        return transferred
    }

    public func data(forType type: PasteboardType) -> Data? {
        if let board {
            Self.lock.lock()
            defer { Self.lock.unlock() }
            return board.values[type]
        }
        let format = type.format
        guard format != 0 else { return nil }
        return withClipboard { () -> Data? in
            guard let memory = GetClipboardData(format), let source = GlobalLock(memory) else { return nil }
            defer { GlobalUnlock(memory) }
            guard let count = Int(exactly: GlobalSize(memory)) else { return nil }
            if type.unicode {
                let units = UnsafeBufferPointer(start: source.assumingMemoryBound(to: UInt16.self), count: count / 2)
                guard let end = units.firstIndex(of: 0) else { return nil }
                return Data(String(decoding: units[..<end], as: UTF16.self).utf8)
            }
            if type == .png || type == .tiff { return Data(bytes: source, count: count) }
            guard count >= MemoryLayout<UInt64>.size else { return nil }
            let size = UInt64(littleEndian: source.loadUnaligned(as: UInt64.self))
            guard size <= UInt64(count - 8) else { return nil }
            return Data(bytes: source.advanced(by: 8), count: Int(size))
        } ?? nil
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
