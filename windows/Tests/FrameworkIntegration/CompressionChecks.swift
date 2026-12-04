#if CRA_COMPLETE_CORE
@testable import CraCore
#endif
import Foundation

func compressionFixtureChecks() -> [(Bool, String)] {
    let plain = Data("Cra folder".utf8)
    let mac = Data([0x73, 0x2e, 0x4a, 0x54, 0x48, 0xcb, 0xcf, 0x49, 0x49, 0x2d, 0x02, 0x00])
    let larger = Data(repeating: 0x41, count: 140_000)
    let compressedLarge = try? (larger as NSData).compressed(using: .zlib)
    let uncompressedLarge = compressedLarge.flatMap { try? $0.decompressed(using: .zlib) }
    return [
        (((try? (mac as NSData).decompressed(using: .zlib)) as Data?) == plain, "reads the Mac raw DEFLATE fixture"),
        (((try? (plain as NSData).compressed(using: .zlib)) as Data?) == mac, "writes the Mac raw DEFLATE fixture"),
        ((uncompressedLarge as Data?) == larger, "round-trips beyond one compression buffer"),
        ((try? (Data(mac.dropLast()) as NSData).decompressed(using: .zlib)) == nil, "rejects a truncated raw DEFLATE stream")
    ]
}
