import CraUpdateHost
import Foundation

struct SignedCraFeed {
    private struct Envelope: Decodable {
        let payload: Data
        let signature: Data
    }

    private struct Payload: Decodable {
        let channel: String
        let feed: Feed
    }

    private struct Feed: Codable {
        let assets: [Asset]

        enum CodingKeys: String, CodingKey { case assets = "Assets" }
    }

    private struct Asset: Codable {
        let packageID: String
        let version: String
        let type: String
        let fileName: String
        let sha1: String?
        let sha256: String
        let size: UInt64
        let notesMarkdown: String?
        let notesHTML: String?

        enum CodingKeys: String, CodingKey {
            case packageID = "PackageId"
            case version = "Version"
            case type = "Type"
            case fileName = "FileName"
            case sha1 = "SHA1"
            case sha256 = "SHA256"
            case size = "Size"
            case notesMarkdown = "NotesMarkdown"
            case notesHTML = "NotesHtml"
        }

        func isValid(expectedPackageID: String) -> Bool {
            type == "Full" && packageID.caseInsensitiveCompare(expectedPackageID) == .orderedSame &&
                !version.isEmpty && size > 0 && size <= UInt64(Int64.max) &&
                fileName.utf8.count <= 240 &&
                fileName.range(of: #"\A[A-Za-z0-9._-]+\.nupkg\z"#, options: .regularExpression) != nil &&
                sha256.range(of: #"\A[0-9A-Fa-f]{64}\z"#, options: .regularExpression) != nil
        }
    }

    let channel: String
    let packageID: String
    let publicKey: Data

    func authenticatedJSON(_ bytes: Data) -> Data? {
        guard !bytes.isEmpty, bytes.count <= 1024 * 1024,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: bytes),
              verifies(envelope),
              let payload = try? JSONDecoder().decode(Payload.self, from: envelope.payload),
              payload.channel == channel,
              payload.feed.assets.allSatisfy({ $0.isValid(expectedPackageID: packageID) }) else { return nil }
        return try? JSONEncoder().encode(payload.feed)
    }

    func decode(_ bytes: UnsafePointer<UInt8>, count: Int) -> UnsafeMutablePointer<CChar>? {
        guard (1...1_048_576).contains(count),
              let json = authenticatedJSON(Data(bytes: bytes, count: count)) else { return nil }
        return json.withUnsafeBytes { buffer in
            CraUpdateCopyFeed(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
    }

    private func verifies(_ envelope: Envelope) -> Bool {
        publicKey.withUnsafeBytes { key in
            envelope.payload.withUnsafeBytes { payload in
                envelope.signature.withUnsafeBytes { signature in
                    CraUpdateVerifySignature(
                        key.bindMemory(to: UInt8.self).baseAddress, key.count,
                        payload.bindMemory(to: UInt8.self).baseAddress, payload.count,
                        signature.bindMemory(to: UInt8.self).baseAddress, signature.count)
                }
            }
        }
    }
}
