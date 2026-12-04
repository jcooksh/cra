import Foundation
@testable import Sparkle

private struct Envelope: Encodable {
    let payload: Data
    let signature: Data
}

private func require(_ condition: Bool, _ description: String) {
    guard condition else {
        print("FAIL " + description)
        exit(1)
    }
    print("PASS " + description)
}

let key = Data(base64Encoded: probePublicKey)!
let bytes = Data(base64Encoded: probePayload)!
let signature = Data(base64Encoded: probeSignature)!
let envelope = try JSONEncoder().encode(Envelope(payload: bytes, signature: signature))
let feed = SignedCraFeed(channel: "win-x64", packageID: "Framework.UpdateProbe", publicKey: key)
let verified = feed.authenticatedJSON(envelope)
require(verified != nil, "the Windows native P-256 verifier authenticated the signed update offer")
let catalog = try JSONSerialization.jsonObject(with: verified!) as? [String: [[String: Any]]]
let version = catalog?["Assets"]?.first?["Version"] as? String
require(UpdateNotice.current(ready: nil, found: version, dismissed: false) == .available(version: "1.2.3"),
        "original Cra update-notice policy consumes the authenticated version")
var tampered = bytes
tampered[tampered.startIndex] ^= 1
let changed = try JSONEncoder().encode(Envelope(payload: tampered, signature: signature))
require(feed.authenticatedJSON(changed) == nil, "the Windows native verifier rejected an altered payload")
require(SignedCraFeed(channel: "win-arm64", packageID: "Framework.UpdateProbe", publicKey: key)
    .authenticatedJSON(envelope) == nil, "the adapter rejected a signed feed for another channel")
require(SignedCraFeed(channel: "win-x64", packageID: "Another.Package", publicKey: key)
    .authenticatedJSON(envelope) == nil, "the adapter rejected a signed feed for another product")
