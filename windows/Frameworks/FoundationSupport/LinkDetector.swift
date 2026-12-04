import Foundation

/// Link checking for Foundation clients on Windows. Cra uses NSDataDetector to find
/// web meeting URLs in calendar descriptions. Ranges are NSString UTF-16 ranges.
final class NSDataDetector {
    struct Match {
        let range: NSRange
        let url: URL?
    }

    private let expression: NSRegularExpression

    init(types: UInt64) throws {
        guard types == NSTextCheckingResult.CheckingType.link.rawValue else {
            throw CocoaError(.featureUnsupported)
        }
        // Include bare Internet host names as well as explicit URL schemes.
        // Final host filtering belongs to the caller (CalendarPreview).
        expression = try NSRegularExpression(
            pattern: #"(?i)(?<![\p{L}\p{N}_@.-])(?:https?://[^\s<>"']+|(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]*[\p{L}\p{N}])?\.)+[\p{L}]{2,63}(?::[0-9]+)?(?:[/?#][^\s<>"']*)?)"#)
    }

    func matches(in text: String, range: NSRange) -> [Match] {
        expression.matches(in: text, range: range).compactMap { hit in
            guard let indices = Range(hit.range, in: text) else { return nil }
            var value = text[indices]
            while let c = value.last {
                if ".,;:!?".contains(c) { value = value.dropLast(); continue }
                if let open = [")": "(", "]": "[", "}": "{"][String(c)],
                   value.filter({ String($0) == open }).count < value.filter({ $0 == c }).count {
                    value = value.dropLast()
                    continue
                }
                break
            }
            let explicit = value.range(of: "://") != nil
            guard let url = URL(string: explicit ? String(value) : "http://" + value),
                  let host = url.host, !host.isEmpty else { return nil }
            return Match(range: NSRange(value.startIndex..<value.endIndex, in: text), url: url)
        }
    }
}
