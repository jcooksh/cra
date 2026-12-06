#if os(Windows)
import Foundation

open class NSAppleEventDescriptor: NSObject {
    open var stringValue: String?
    open var int32Value: Int32 { 0 }
    open var booleanValue: Bool { false }

    public override init() {
        self.stringValue = nil
        super.init()
    }

    public init(string: String) {
        self.stringValue = string
        super.init()
    }

    public class func null() -> NSAppleEventDescriptor {
        NSAppleEventDescriptor()
    }
}

open class NSScriptCommandDescription: NSObject {
    open var suiteName: String
    open var commandName: String
    open var appleEventClassCode: UInt32
    open var appleEventCode: UInt32

    public override init() {
        self.suiteName = ""
        self.commandName = ""
        self.appleEventClassCode = 0
        self.appleEventCode = 0
        super.init()
    }
}

open class NSScriptClassDescription: NSObject {
    public let describedClass: AnyClass?

    public override init() {
        self.describedClass = nil
        super.init()
    }

    public init?(for aClass: AnyClass) {
        self.describedClass = aClass
        super.init()
    }

    open var suiteName: String? { nil }
    open var className: String? { describedClass.map { String(describing: $0) } }
    open var superclassDescription: NSScriptClassDescription? { nil }

    open func classDescription(forKey key: String) -> NSScriptClassDescription? {
        NSScriptClassDescription(for: NSObject.self)
    }
}

open class NSScriptObjectSpecifier: NSObject {
    open var containerClassDescription: NSScriptClassDescription?
    open var containerSpecifier: NSScriptObjectSpecifier?
    open var containerIsObjectBeingTested: Bool = false
    open var containerIsRangeContainerObject: Bool = false
    open var key: String
    open var childSpecifier: NSScriptObjectSpecifier?

    open var keyClassDescription: NSScriptClassDescription? {
        containerClassDescription?.classDescription(forKey: key) ?? containerClassDescription
    }

    open var objectsByEvaluatingSpecifier: Any? { nil }
    open var descriptor: NSAppleEventDescriptor? { nil }

    public init(
        containerClassDescription classDesc: NSScriptClassDescription,
        containerSpecifier container: NSScriptObjectSpecifier?,
        key property: String
    ) {
        self.containerClassDescription = classDesc
        self.containerSpecifier = container
        self.key = property
        super.init()
    }

    public convenience init?(
        containerSpecifier container: NSScriptObjectSpecifier,
        key property: String
    ) {
        guard let desc = container.keyClassDescription else { return nil }
        self.init(containerClassDescription: desc, containerSpecifier: container, key: property)
    }
}

open class NSUniqueIDSpecifier: NSScriptObjectSpecifier {
    open var uniqueID: Any

    public init(
        containerClassDescription classDesc: NSScriptClassDescription,
        containerSpecifier container: NSScriptObjectSpecifier?,
        key property: String,
        uniqueID: Any
    ) {
        self.uniqueID = uniqueID
        super.init(containerClassDescription: classDesc, containerSpecifier: container, key: property)
    }
}

open class NSIndexSpecifier: NSScriptObjectSpecifier {
    open var index: Int

    public init(
        containerClassDescription classDesc: NSScriptClassDescription,
        containerSpecifier container: NSScriptObjectSpecifier?,
        key property: String,
        index: Int
    ) {
        self.index = index
        super.init(containerClassDescription: classDesc, containerSpecifier: container, key: property)
    }
}

open class NSNameSpecifier: NSScriptObjectSpecifier {
    open var name: String

    public init(
        containerClassDescription classDesc: NSScriptClassDescription,
        containerSpecifier container: NSScriptObjectSpecifier?,
        key property: String,
        name: String
    ) {
        self.name = name
        super.init(containerClassDescription: classDesc, containerSpecifier: container, key: property)
    }
}

open class NSPropertySpecifier: NSScriptObjectSpecifier {}
open class NSRangeSpecifier: NSScriptObjectSpecifier {}
open class NSRelativeSpecifier: NSScriptObjectSpecifier {}
open class NSMiddleSpecifier: NSScriptObjectSpecifier {}
open class NSRandomSpecifier: NSScriptObjectSpecifier {}

open class NSScriptCommand: NSObject {
    private static let currentCommandThreadKey = "cra.currentScriptCommand"

    open var commandDescription: NSScriptCommandDescription
    open var directParameter: Any?
    open var receiversSpecifier: NSScriptObjectSpecifier?
    open var evaluatedReceivers: Any?
    open var arguments: [String: Any]?
    open var evaluatedArguments: [String: Any]?
    open var scriptErrorNumber: Int = 0
    open var scriptErrorString: String?
    open var scriptErrorOffendingObjectDescriptor: NSAppleEventDescriptor?
    open var scriptErrorExpectedTypeDescriptor: NSAppleEventDescriptor?
    open var isWellFormed: Bool { true }

    public override init() {
        self.commandDescription = NSScriptCommandDescription()
        super.init()
    }

    public init(commandDescription commandDef: NSScriptCommandDescription) {
        self.commandDescription = commandDef
        super.init()
    }

    public class func current() -> NSScriptCommand? {
        Thread.current.threadDictionary[currentCommandThreadKey] as? NSScriptCommand
    }

    open func performDefaultImplementation() -> Any? {
        nil
    }

    open func execute() -> Any? {
        let previous = Thread.current.threadDictionary[Self.currentCommandThreadKey]
        Thread.current.threadDictionary[Self.currentCommandThreadKey] = self
        defer {
            if let previous {
                Thread.current.threadDictionary[Self.currentCommandThreadKey] = previous
            } else {
                Thread.current.threadDictionary.removeObject(forKey: Self.currentCommandThreadKey)
            }
        }
        return performDefaultImplementation()
    }

    open func suspendExecution() {}
    open func resumeExecution(withResult result: Any?) {}
}

open class NSAppleScript: NSObject {
    public static let errorMessage = "NSAppleScriptErrorMessage"
    public static let errorNumber = "NSAppleScriptErrorNumber"
    public static let errorAppName = "NSAppleScriptErrorAppName"
    public static let errorBriefMessage = "NSAppleScriptErrorBriefMessage"
    public static let errorRange = "NSAppleScriptErrorRange"

    public let source: String?
    public var isCompiled: Bool { false }

    public init?(source: String) {
        self.source = source
        super.init()
    }

    public init?(contentsOf url: URL, error errorInfo: UnsafeMutablePointer<NSDictionary?>?) {
        self.source = try? String(contentsOf: url, encoding: .utf8)
        super.init()
        if self.source == nil {
            errorInfo?.pointee = NSDictionary(dictionary: [
                Self.errorNumber: -1708,
                Self.errorMessage: "Could not read AppleScript source.",
            ])
            return nil
        }
    }

    public func compileAndReturnError(_ errorInfo: UnsafeMutablePointer<NSDictionary?>?) -> Bool {
        errorInfo?.pointee = NSDictionary(dictionary: [
            Self.errorNumber: -1708,
            Self.errorMessage: "AppleScript is not available on Windows.",
        ])
        return false
    }

    public func executeAndReturnError(
        _ errorInfo: UnsafeMutablePointer<NSDictionary?>?
    ) -> NSAppleEventDescriptor? {
        errorInfo?.pointee = NSDictionary(dictionary: [
            Self.errorNumber: -1708,
            Self.errorMessage: "AppleScript is not available on Windows.",
        ])
        return nil
    }
}
#endif
