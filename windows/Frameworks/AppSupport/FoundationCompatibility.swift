#if os(Windows)
import Foundation
import WinHost

// Disambiguate Foundation.UUID from WinSDK.UUID in files that import WinSDK.
public typealias UUID = Foundation.UUID

@inline(__always)
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    try body()
}

// MARK: - Ubiquitous / iCloud Item Status

public struct URLUbiquitousItemDownloadingStatus: Hashable, Equatable, RawRepresentable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let notDownloaded = URLUbiquitousItemDownloadingStatus(rawValue: "NSURLUbiquitousItemDownloadingStatusNotDownloaded")
    public static let downloaded = URLUbiquitousItemDownloadingStatus(rawValue: "NSURLUbiquitousItemDownloadingStatusDownloaded")
    public static let current = URLUbiquitousItemDownloadingStatus(rawValue: "NSURLUbiquitousItemDownloadingStatusCurrent")
}

extension URLResourceKey {
    public static let ubiquitousItemDownloadingStatusKey = URLResourceKey(rawValue: "NSURLUbiquitousItemDownloadingStatusKey")
    public static let isUbiquitousItemKey = URLResourceKey(rawValue: "NSURLIsUbiquitousItemKey")
    public static let ubiquitousItemIsDownloadingKey = URLResourceKey(rawValue: "NSURLUbiquitousItemIsDownloadingKey")
    public static let ubiquitousItemIsUploadedKey = URLResourceKey(rawValue: "NSURLUbiquitousItemIsUploadedKey")
    public static let ubiquitousItemIsUploadingKey = URLResourceKey(rawValue: "NSURLUbiquitousItemIsUploadingKey")
}

extension URLResourceValues {
    public var ubiquitousItemDownloadingStatus: URLUbiquitousItemDownloadingStatus? { nil }
    public var isUbiquitousItem: Bool? { false }
    public var ubiquitousItemIsDownloading: Bool? { false }
    public var ubiquitousItemIsUploaded: Bool? { nil }
    public var ubiquitousItemIsUploading: Bool? { false }
}

extension NSNotification.Name {
    public static let NSUbiquityIdentityDidChange = NSNotification.Name("NSUbiquityIdentityDidChangeNotification")
    public static let NSMetadataQueryDidStartGathering = NSNotification.Name("NSMetadataQueryDidStartGatheringNotification")
    public static let NSMetadataQueryGatheringProgress = NSNotification.Name("NSMetadataQueryGatheringProgressNotification")
    public static let NSMetadataQueryDidFinishGathering = NSNotification.Name("NSMetadataQueryDidFinishGatheringNotification")
    public static let NSMetadataQueryDidUpdate = NSNotification.Name("NSMetadataQueryDidUpdateNotification")
}

// MARK: - FileManager Ubiquity & Recycle Bin

extension FileManager {
    public var ubiquityIdentityToken: (any NSCoding & NSCopying & NSObjectProtocol)? { nil }

    public func url(forUbiquityContainerIdentifier containerIdentifier: String?) -> URL? { nil }

    public func startDownloadingUbiquitousItem(at url: URL) throws {}

    public func trashItem(
        at url: URL,
        resultingItemURL outResultingURL: UnsafeMutablePointer<NSURL?>?
    ) throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        var native = url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "\\")
        if native.first == "\\", native.dropFirst().dropFirst().first == ":" { native.removeFirst() }
        var destination: URL?
        let status = Array(native.utf16).withUnsafeBufferPointer { path in
            withUnsafeMutablePointer(to: &destination) { dest in
                craWorkspaceRecycle(path.baseAddress, path.count, dest) { context, name in
                    guard let context, let name else { return }
                    context.assumingMemoryBound(to: URL?.self).pointee =
                        URL(fileURLWithPath: String(decodingCString: name, as: UTF16.self))
                }
            }
        }
        guard status >= 0 else {
            throw NSError(domain: "NSWin32ErrorDomain", code: Int(status), userInfo: [NSURLErrorKey: url])
        }
        if let destination {
            outResultingURL?.pointee = destination as NSURL
        }
    }
}

// MARK: - NSMetadataQuery & NSMetadataItem

public let NSMetadataQueryUserHomeScope = "NSMetadataQueryUserHomeScope"
public let NSMetadataQueryLocalComputerScope = "NSMetadataQueryLocalComputerScope"
public let NSMetadataQueryNetworkScope = "NSMetadataQueryNetworkScope"
public let NSMetadataQueryIndexedLocalComputerScope = "NSMetadataQueryIndexedLocalComputerScope"
public let NSMetadataQueryIndexedNetworkScope = "NSMetadataQueryIndexedNetworkScope"
public let NSMetadataQueryUbiquitousDocumentsScope = "NSMetadataQueryUbiquitousDocumentsScope"
public let NSMetadataQueryUbiquitousDataScope = "NSMetadataQueryUbiquitousDataScope"
public let NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope = "NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope"

public let NSMetadataItemFSNameKey = "kMDItemFSName"
public let NSMetadataItemDisplayNameKey = "kMDItemDisplayName"
public let NSMetadataItemURLKey = "kMDItemURL"
public let NSMetadataItemPathKey = "kMDItemPath"
public let NSMetadataItemFSSizeKey = "kMDItemFSSize"
public let NSMetadataItemFSCreationDateKey = "kMDItemFSCreationDate"
public let NSMetadataItemFSContentChangeDateKey = "kMDItemFSContentChangeDate"
public let NSMetadataUbiquitousItemDownloadingStatusKey = "NSMetadataUbiquitousItemDownloadingStatusKey"

open class NSMetadataItem: NSObject {
    private let attributes: [String: Any]

    public override init() {
        self.attributes = [:]
        super.init()
    }

    public init?(url: URL) {
        self.attributes = [
            NSMetadataItemURLKey: url,
            NSMetadataItemPathKey: url.path,
            NSMetadataItemFSNameKey: url.lastPathComponent,
        ]
        super.init()
    }

    open func value(forAttribute key: String) -> Any? {
        attributes[key]
    }

    open func values(forAttributes keys: [String]) -> [String: Any]? {
        var result: [String: Any] = [:]
        for key in keys {
            if let value = attributes[key] { result[key] = value }
        }
        return result
    }

    open var attributesList: [String] { Array(attributes.keys) }
}

open class NSMetadataQuery: NSObject {
    open var predicate: NSPredicate?
    open var sortDescriptors: [NSSortDescriptor] = []
    open var valueListAttributes: [String] = []
    open var groupingAttributes: [String]?
    open var notificationBatchingInterval: TimeInterval = 1.0
    open var searchScopes: [Any] = []
    open var searchItems: [Any]?
    open var operationQueue: OperationQueue?

    private var started = false

    open var isStarted: Bool { started }
    open var isGathering: Bool { false }
    open var isStopped: Bool { !started }
    open var results: [Any] { [] }
    open var resultCount: Int { results.count }

    open func result(at idx: Int) -> Any { results[idx] }

    @discardableResult
    open func start() -> Bool {
        started = true
        return true
    }

    open func stop() {
        started = false
    }

    open func disableUpdates() {}
    open func enableUpdates() {}
}

// MARK: - NSUserActivity (Handoff)

public let NSUserActivityTypeBrowsingWeb = "NSUserActivityTypeBrowsingWeb"

public protocol NSUserActivityRestoring: NSObjectProtocol {
    func restoreUserActivityState(_ userActivity: NSUserActivity)
}

open class NSUserActivity: NSObject {
    public let activityType: String
    open var title: String?
    open var userInfo: [AnyHashable: Any]?
    open var requiredUserInfoKeys: Set<String>?
    open var needsSave: Bool = false
    open var webpageURL: URL?
    open var referrerURL: URL?
    open var expirationDate: Date?
    open var keywords: Set<String> = []
    open var isEligibleForHandoff: Bool = true
    open var isEligibleForSearch: Bool = false
    open var isEligibleForPublicIndexing: Bool = false

    public init(activityType: String) {
        self.activityType = activityType
        super.init()
    }

    open func addUserInfoEntries(from otherDictionary: [AnyHashable: Any]) {
        var merged = userInfo ?? [:]
        for (key, value) in otherDictionary { merged[key] = value }
        userInfo = merged
    }

    open func becomeCurrent() {}
    open func resignCurrent() {}
    open func invalidate() {}
}

// MARK: - NSException

public struct NSExceptionName: RawRepresentable, Equatable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let genericException = NSExceptionName("NSGenericException")
    public static let rangeException = NSExceptionName("NSRangeException")
    public static let invalidArgumentException = NSExceptionName("NSInvalidArgumentException")
    public static let internalInconsistencyException = NSExceptionName("NSInternalInconsistencyException")
    public static let mallocException = NSExceptionName("NSMallocException")
    public static let objectInaccessibleException = NSExceptionName("NSObjectInaccessibleException")
    public static let objectNotAvailableException = NSExceptionName("NSObjectNotAvailableException")
    public static let destinationInvalidException = NSExceptionName("NSDestinationInvalidException")
    public static let portTimeoutException = NSExceptionName("NSPortTimeoutException")
    public static let invalidSendPortException = NSExceptionName("NSInvalidSendPortException")
    public static let invalidReceivePortException = NSExceptionName("NSInvalidReceivePortException")
    public static let portSendException = NSExceptionName("NSPortSendException")
    public static let portReceiveException = NSExceptionName("NSPortReceiveException")
}

open class NSException: NSObject {
    public let name: NSExceptionName
    public let reason: String?
    public let userInfo: [AnyHashable: Any]?

    public init(
        name aName: NSExceptionName,
        reason aReason: String?,
        userInfo aUserInfo: [AnyHashable: Any]? = nil
    ) {
        self.name = aName
        self.reason = aReason
        self.userInfo = aUserInfo
        super.init()
    }

    open func raise() {
        NSLog("NSException (%@): %@", name.rawValue, reason ?? "")
    }
}

// MARK: - POSIXErrorCode, Thread, NSMutableAttributedString

extension POSIXErrorCode {
    public static var ECONNREFUSED: POSIXErrorCode {
        POSIXErrorCode(rawValue: 107) ?? POSIXErrorCode(rawValue: 5) ?? .EACCES
    }

    public static var EADDRINUSE: POSIXErrorCode {
        POSIXErrorCode(rawValue: 100) ?? POSIXErrorCode(rawValue: 16) ?? .EACCES
    }
}

extension Thread {
    private static let qosKey = "cra.thread.qualityOfService"

    public var qualityOfService: QualityOfService {
        get {
            (threadDictionary[Self.qosKey] as? Int).flatMap(QualityOfService.init(rawValue:)) ?? .default
        }
        set {
            threadDictionary[Self.qosKey] = newValue.rawValue
        }
    }
}

extension NSMutableAttributedString {
    public convenience init() {
        self.init(string: "")
    }
}

// MARK: - NSPredicate

extension NSPredicate {
    public convenience init(format predicateFormat: String, argumentArray arguments: [Any]?) {
        let trimmed = predicateFormat.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let result = trimmed != "FALSEPREDICATE"
        self.init(block: { _, _ in result })
    }

    public convenience init(format predicateFormat: String, _ args: Any...) {
        self.init(format: predicateFormat, argumentArray: args)
    }
}

// MARK: - AttributeScopes & AttributedString

extension AttributeScopes {
    public struct AppKitAttributes: AttributeScope {
        public let foundation: FoundationAttributes
        public typealias DecodingConfiguration = AttributeScopeCodableConfiguration
        public typealias EncodingConfiguration = AttributeScopeCodableConfiguration
    }

    public var appKit: AppKitAttributes.Type { AppKitAttributes.self }
}

extension AttributedString {
    public init<S: AttributeScope>(
        _ nsStr: NSAttributedString,
        including scope: S.Type
    ) throws {
        var result = AttributedString(nsStr.string)
        let fullRange = NSRange(location: 0, length: nsStr.length)
        let linkKey = NSAttributedString.Key("NSLink")
        nsStr.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            guard let swiftRange = Range(range, in: nsStr.string),
                  let lower = AttributedString.Index(swiftRange.lowerBound, within: result),
                  let upper = AttributedString.Index(swiftRange.upperBound, within: result) else {
                return
            }
            if let link = attrs[linkKey] as? URL {
                result[lower..<upper].link = link
            } else if let linkString = attrs[linkKey] as? String, let link = URL(string: linkString) {
                result[lower..<upper].link = link
            }
        }
        self = result
    }

    public init<S: AttributeScope>(
        _ nsStr: NSAttributedString,
        including scope: KeyPath<AttributeScopes, S.Type>
    ) throws {
        try self.init(nsStr, including: S.self)
    }
}
#endif
