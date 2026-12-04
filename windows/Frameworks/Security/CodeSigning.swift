import CraAuthenticode
import Foundation

public struct SecCSFlags: OptionSet {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

public let errSecSuccess: Int32 = 0
public let kSecCSDoNotValidateResources: UInt32 = 1 << 2
public let kSecCSSigningInformation: UInt32 = 1 << 1
public let kSecCodeInfoTeamIdentifier = "teamid"

private let errSecParam: Int32 = -50
private let errSecCSSignatureFailed: Int32 = -67061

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
