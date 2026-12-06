#if os(Windows)
import Foundation
import WinSDK

public protocol NSFilePresenter: NSObjectProtocol {
    var presentedItemURL: URL? { get }
    var presentedItemOperationQueue: OperationQueue { get }
}

public final class NSFileAccessIntent: NSObject {
    public let url: URL
    public let readingOptions: NSFileCoordinator.ReadingOptions?
    public let writingOptions: NSFileCoordinator.WritingOptions?

    private init(
        url: URL,
        readingOptions: NSFileCoordinator.ReadingOptions?,
        writingOptions: NSFileCoordinator.WritingOptions?
    ) {
        self.url = url
        self.readingOptions = readingOptions
        self.writingOptions = writingOptions
        super.init()
    }

    public class func readingIntent(
        with url: URL,
        options: NSFileCoordinator.ReadingOptions = []
    ) -> NSFileAccessIntent {
        NSFileAccessIntent(url: url, readingOptions: options, writingOptions: nil)
    }

    public class func writingIntent(
        with url: URL,
        options: NSFileCoordinator.WritingOptions = []
    ) -> NSFileAccessIntent {
        NSFileAccessIntent(url: url, readingOptions: nil, writingOptions: options)
    }
}

/// Serializes coordinated file access across cooperating Cra processes on Windows
/// using the same deterministic named kernel mutex scheme as CraCore.
public final class NSFileCoordinator: NSObject {
    public struct ReadingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let withoutChanges = ReadingOptions(rawValue: 1 << 0)
        public static let resolvesSymbolicLink = ReadingOptions(rawValue: 1 << 1)
        public static let immediatelyAvailableMetadataOnly = ReadingOptions(rawValue: 1 << 2)
        public static let forUploading = ReadingOptions(rawValue: 1 << 3)
    }

    public struct WritingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let forDeleting = WritingOptions(rawValue: 1 << 0)
        public static let forMoving = WritingOptions(rawValue: 1 << 1)
        public static let forMerging = WritingOptions(rawValue: 1 << 2)
        public static let forReplacing = WritingOptions(rawValue: 1 << 3)
        public static let contentIndependentMetadataOnly = WritingOptions(rawValue: 1 << 4)
    }

    public var purposeIdentifier: String = ""
    private let filePresenter: (any NSFilePresenter)?

    public override init() {
        self.filePresenter = nil
        super.init()
    }

    public init(filePresenter filePresenterOrNil: (any NSFilePresenter)?) {
        self.filePresenter = filePresenterOrNil
        super.init()
    }

    public func coordinate(
        readingItemAt url: URL,
        options: ReadingOptions = [],
        error outError: UnsafeMutablePointer<NSError?>?,
        byAccessor reader: (URL) -> Void
    ) {
        let resolved = options.contains(.resolvesSymbolicLink) ? url.resolvingSymlinksInPath() : url
        Self.withLockedURLs([resolved], error: outError) {
            reader(resolved)
        }
    }

    public func coordinate(
        writingItemAt url: URL,
        options: WritingOptions = [],
        error outError: UnsafeMutablePointer<NSError?>?,
        byAccessor writer: (URL) -> Void
    ) {
        Self.withLockedURLs([url], error: outError) {
            writer(url)
        }
    }

    public func coordinate(
        readingItemAt readingURL: URL,
        options readingOptions: ReadingOptions = [],
        writingItemAt writingURL: URL,
        options writingOptions: WritingOptions = [],
        error outError: UnsafeMutablePointer<NSError?>?,
        byAccessor readerWriter: (URL, URL) -> Void
    ) {
        let resolvedRead = readingOptions.contains(.resolvesSymbolicLink) ? readingURL.resolvingSymlinksInPath() : readingURL
        Self.withLockedURLs([resolvedRead, writingURL], error: outError) {
            readerWriter(resolvedRead, writingURL)
        }
    }

    public func coordinate(
        writingItemAt url1: URL,
        options options1: WritingOptions = [],
        writingItemAt url2: URL,
        options options2: WritingOptions = [],
        error outError: UnsafeMutablePointer<NSError?>?,
        byAccessor writer: (URL, URL) -> Void
    ) {
        Self.withLockedURLs([url1, url2], error: outError) {
            writer(url1, url2)
        }
    }

    public func coordinate(
        with intents: [NSFileAccessIntent],
        queue: OperationQueue,
        byAccessor accessor: @escaping (Error?) -> Void
    ) {
        let urls = intents.map(\.url)
        queue.addOperation {
            var coordinationError: NSError?
            Self.withLockedURLs(urls, error: &coordinationError) {
                accessor(nil)
            }
            if let coordinationError {
                accessor(coordinationError)
            }
        }
    }

    public func item(at oldURL: URL, willMoveTo newURL: URL) {}
    public func item(at oldURL: URL, didMoveTo newURL: URL) {}
    public func cancel() {}

    private static func withLockedURLs(
        _ urls: [URL],
        error outError: UnsafeMutablePointer<NSError?>?,
        body: () -> Void
    ) {
        let names = Array(Set(urls.map(Self.mutexName(for:)))).sorted()
        var acquired: [HANDLE] = []
        acquired.reserveCapacity(names.count)
        defer {
            for handle in acquired.reversed() {
                _ = ReleaseMutex(handle)
                _ = CloseHandle(handle)
            }
        }

        for name in names {
            let wide = Array(name.utf16) + [0]
            guard let mutex = wide.withUnsafeBufferPointer({ CreateMutexW(nil, false, $0.baseAddress) }) else {
                outError?.pointee = NSError(domain: "Win32", code: Int(GetLastError()))
                return
            }
            let wait = WaitForSingleObject(mutex, INFINITE)
            guard wait == WAIT_OBJECT_0 || wait == UInt32(0x80) /* WAIT_ABANDONED */ else {
                let code = Int(GetLastError())
                _ = CloseHandle(mutex)
                outError?.pointee = NSError(domain: "Win32", code: code)
                return
            }
            acquired.append(mutex)
        }

        body()
    }

    private static func mutexName(for url: URL) -> String {
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent)
            .standardizedFileURL.path.lowercased()
        let hash = path.utf8.reduce(UInt64(14_695_981_039_346_656_037)) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
        return "Local\\Cra-NSFileCoordinator-\(String(hash, radix: 16))"
    }
}
#endif
