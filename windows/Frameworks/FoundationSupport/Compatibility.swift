import CraLocaleSupport
import Foundation

enum CraWindowsFoundation {
    static func preferredLocalizations(from available: [String], forPreferences preferences: [String]) -> [String] {
        var result = [CChar](repeating: 0, count: 256)
        let length = withLocaleIdentifiers(available) { available in
            withLocaleIdentifiers(preferences) { preferred in
                result.withUnsafeMutableBufferPointer {
                    craPreferredLocale(available.baseAddress, Int32(available.count),
                                       preferred.baseAddress, Int32(preferred.count),
                                       $0.baseAddress, Int32($0.count))
                }
            }
        }
        if length > 0 {
            let identifier = String(decoding: result.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self)
            let match = identifier.replacingOccurrences(of: "_", with: "-")
            if let offered = available.first(where: { $0.caseInsensitiveCompare(match) == .orderedSame }) {
                return [offered]
            }
        }
        let english = available.first { $0 == "en" || $0 == "en-US" }
        return (english ?? available.first).map { [$0] } ?? []
    }

    private static func withLocaleIdentifiers<Result>(
        _ identifiers: [String], _ body: (UnsafeMutableBufferPointer<UnsafePointer<CChar>?>) -> Result
    ) -> Result {
        let identifiers = identifiers.map(\.utf8CString)
        return identifiers.flatMap { $0 }.withUnsafeBufferPointer { bytes in
            var offset = 0
            var pointers: [UnsafePointer<CChar>?] = identifiers.map { identifier in
                defer { offset += identifier.count }
                return bytes.baseAddress?.advanced(by: offset)
            }
            return pointers.withUnsafeMutableBufferPointer { body($0) }
        }
    }

    static func double(_ value: Any?) -> Double? {
        // Corelibs JSONSerialization may bridge long decimal values through
        // NSDecimalNumber. Convert the preserved decimal directly to binary64.
        if let decimal = value as? NSDecimalNumber { return Double(decimal.stringValue) }
        return value as? Double
    }
}

extension String {
    func craContainsWholeCharacters(_ query: String) -> Bool {
        // The Windows Foundation range search can find a combining mark
        // inside a grapheme. Cra's NFC byte prefilter assumes whole Characters.
        guard !query.isEmpty else { return false }
        return indices.contains { self[$0...].starts(with: query) }
    }
}
