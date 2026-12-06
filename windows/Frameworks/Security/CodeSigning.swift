import CraAuthenticode
import Foundation
#if canImport(CoreFoundation)
@_exported import CoreFoundation
#endif

public struct SecCSFlags: OptionSet {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

public let errSecSuccess: Int32 = 0
public let errSecUnimplemented: Int32 = -4
public let errSecDuplicateItem: Int32 = -25299
public let errSecItemNotFound: Int32 = -25300

public let kSecCSDoNotValidateResources: UInt32 = 1 << 2
public let kSecCSSigningInformation: UInt32 = 1 << 1
public let kSecCodeInfoTeamIdentifier = "teamid"
public let kSecCodeInfoIdentifier = "identifier"
public let kSecGuestAttributePid = "pid"

public let kSecClass = "class"
public let kSecClassGenericPassword = "genp"
public let kSecAttrService = "svce"
public let kSecAttrAccount = "acct"
public let kSecAttrLabel = "labl"
public let kSecValueData = "v_Data"
public let kSecReturnData = "r_Data"
public let kSecMatchLimit = "m_Limit"
public let kSecMatchLimitOne = "m_LimitOne"
public let kSecMatchLimitAll = "m_LimitAll"

private let errSecParam: Int32 = -50
private let errSecCSSignatureFailed: Int32 = -67061

public struct SecCode {
    fileprivate let pid: Int32?

    fileprivate init(pid: Int32? = nil) {
        self.pid = pid
    }
}

public struct SecStaticCode {
    fileprivate let executable: URL

    fileprivate func signer() -> String? {
        var hash = [UInt8](repeating: 0, count: Int(CRA_SIGNER_SHA256_BYTES))
        let verified = executable.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return String(cString: path).withCString(encodedAs: UTF16.self) {
                CraGetAuthenticodeSigner($0, &hash)
            }
        }
        guard verified else { return nil }
        return "authenticode-sha256:" + hash.map { String(format: "%02x", $0) }.joined()
    }
}

public func SecItemCopyMatching(
    _ query: [String: Any], _ result: UnsafeMutablePointer<AnyObject?>?
) -> Int32 {
    result?.pointee = nil
    return errSecItemNotFound
}

public func SecItemAdd(
    _ attributes: [String: Any], _ result: UnsafeMutablePointer<AnyObject?>?
) -> Int32 {
    result?.pointee = nil
    return errSecUnimplemented
}

public func SecItemDelete(_ query: [String: Any]) -> Int32 {
    errSecItemNotFound
}

public func SecCodeCopySelf(
    _ flags: SecCSFlags, _ selfCode: inout SecCode?
) -> Int32 {
    selfCode = nil
    return errSecUnimplemented
}

public func SecCodeCopyGuestWithAttributes(
    _ host: SecCode?, _ attributes: [String: Any]?, _ flags: SecCSFlags, _ guest: inout SecCode?
) -> Int32 {
    guest = nil
    return errSecUnimplemented
}

public func SecCodeCopyStaticCode(
    _ code: SecCode, _ flags: SecCSFlags, _ staticCode: inout SecStaticCode?
) -> Int32 {
    staticCode = nil
    return errSecUnimplemented
}

public func SecStaticCodeCreateWithPath(
    _ path: URL, _ flags: SecCSFlags, _ code: inout SecStaticCode?
) -> Int32 {
    code = nil
    guard path.isFileURL, flags.isEmpty else { return errSecParam }
    var directory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path.path, isDirectory: &directory) else { return errSecParam }
    // Bundle.main points at the containing directory for the installed Cra
    // executable. Resolve the designated executable without scanning siblings.
    let executable = directory.boolValue ? path.appendingPathComponent("Cra.exe", isDirectory: false) : path
    guard executable.pathExtension.lowercased() == "exe" else { return errSecParam }
    code = SecStaticCode(executable: executable)
    return errSecSuccess
}

public func SecStaticCodeCheckValidity(
    _ code: SecStaticCode, _ flags: SecCSFlags, _ requirement: Never?
) -> Int32 {
    guard flags == SecCSFlags(rawValue: kSecCSDoNotValidateResources) else { return errSecParam }
    return code.signer() == nil ? errSecCSSignatureFailed : errSecSuccess
}

public func SecCodeCopySigningInformation(
    _ code: SecStaticCode, _ flags: SecCSFlags, _ information: inout [String: Any]?
) -> Int32 {
    information = nil
    guard flags == SecCSFlags(rawValue: kSecCSSigningInformation) else { return errSecParam }
    guard let signer = code.signer() else { return errSecCSSignatureFailed }
    information = [kSecCodeInfoTeamIdentifier: signer]
    return errSecSuccess
}
