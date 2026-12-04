import Foundation

/// The address and search decisions shared by the desktop command bars.
public enum CommandBarInput {
    public enum Target: Equatable {
        case navigate(String)
        case search(String)
    }

    public static func query(_ text: String) -> String {
        ChromePageAddress.query(text.lowercased())
    }

    public static func target(_ text: String, search: (String) -> String) -> Target {
        if TypedURL.looksLikeURL(text) { return .navigate(TypedURL.fromInput(text)) }
        return .search(search(text))
    }

    public static func displayAddress(_ address: String) -> String {
        var value = ChromePageAddress.display(address)
        for prefix in ["https://www.", "http://www.", "https://", "http://"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
            break
        }
        if value.hasSuffix("/") { value.removeLast() }
        if value.count > 70 { value = String(value.prefix(67)) + "…" }
        return value
    }

    public static func key(title: String, address: String) -> CommandBarScore.Key {
        .init(title: title.lowercased(), url: displayAddress(address).lowercased(), host: (URL(string: address)?.host ?? "").lowercased())
    }
}
