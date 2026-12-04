import Foundation

private enum Failure: Error {
    case check(String)
}

@main struct CodeSigningCompatibilityChecks {
    static func main() throws {
        guard CommandLine.arguments.count == 4,
              CommandLine.arguments[1...2] == ["--self-test", "--result"] else {
            throw Failure.check("Expected --self-test --result <receipt>.")
        }

        let process = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let fixtures = process.deletingLastPathComponent().appendingPathComponent("fixtures", isDirectory: true)
        let installed = fixtures.appendingPathComponent("installed", isDirectory: true)
        let signed = installed.appendingPathComponent("Cra.exe")
        let other = fixtures.appendingPathComponent("other.exe")
        let tampered = fixtures.appendingPathComponent("tampered.exe")
        let receipt = URL(fileURLWithPath: CommandLine.arguments[3])
        let expected = try String(contentsOf: fixtures.appendingPathComponent("expected-signers.txt"), encoding: .utf8)
            .split(whereSeparator: \.isNewline).map(String.init)
        guard expected.count == 2, expected[0] != expected[1] else {
            throw Failure.check("Expected two separately signed trusted executables.")
        }
        var messages: [String] = []

        func check(_ name: String, _ valid: @autoclosure () -> Bool) throws {
            let line = "\(valid() ? "PASS" : "FAIL") \(name)"
            messages.append(line)
            print(line)
            try (messages.joined(separator: "\n") + "\n").write(to: receipt, atomically: false, encoding: .utf8)
            if line.hasPrefix("FAIL") { throw Failure.check(name) }
        }

        let signer = NewestCopy.teamID(of: signed)
        try check("embedded trusted signature returns the expected SHA-256 certificate identity", signer == expected[0])
        try check("installed directory resolves its Cra.exe", NewestCopy.teamID(of: installed) == signer)
        let otherSigner = NewestCopy.teamID(of: other)
        try check("another trusted certificate returns its own identity", otherSigner == expected[1])

        try check("unsigned executable has no signer", NewestCopy.teamID(of: process) == nil)
        try check("untrusted signature has no signer", NewestCopy.teamID(of: fixtures.appendingPathComponent("untrusted.exe")) == nil)
        try check("multiple signatures have no signer", NewestCopy.teamID(of: fixtures.appendingPathComponent("ambiguous.exe")) == nil)
        try check("directory without Cra.exe has no signer", NewestCopy.teamID(of: fixtures.appendingPathComponent("unexpected")) == nil)
        try check("missing executable has no signer", NewestCopy.teamID(of: fixtures.appendingPathComponent("missing.exe")) == nil)

        var data = try Data(contentsOf: signed)
        guard let header = readInt(data, offset: 0x3c, size: 4),
              let optionalHeaderSize = readInt(data, offset: header + 20, size: 2),
              let rawData = readInt(data, offset: header + 24 + optionalHeaderSize + 20, size: 4),
              rawData > header + 24 + optionalHeaderSize, rawData < data.count else {
            throw Failure.check("Invalid trusted PE fixture.")
        }
        data[rawData] ^= 1
        try data.write(to: tampered)
        try check("modifying an authenticated PE section invalidates the signer", NewestCopy.teamID(of: tampered) == nil)
        try check("framework integration finished", true)
    }

    private static func readInt(_ data: Data, offset: Int, size: Int) -> Int? {
        guard offset >= 0, offset <= data.count - size else { return nil }
        return (0..<size).reduce(into: 0) { result, byte in
            result |= Int(data[offset + byte]) << (8 * byte)
        }
    }
}
