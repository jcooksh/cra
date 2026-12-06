import AppKit

/// The clipboard's text as a new tab (Zen's ⌘ + New Tab; Chrome's "Paste and Go" / "Paste and Search").
struct ClipboardPaste: Equatable {
    let isAddress: Bool
    /// The text itself where it can be read without macOS's paste alert, else nil.
    let text: String?

    var title: String { isAddress ? "Paste and Go" : "Paste and Search" }

    /// What the clipboard holds. macOS can classify clipboard text without requesting its contents.
    @MainActor static func peek(in pasteboard: NSPasteboard? = nil) async -> ClipboardPaste? {
        let board = pasteboard ?? .general
        guard board.types?.contains(.string) == true else { return nil }
        #if os(macOS)
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow {
            guard let found = try? await board.detectedPatterns(for: [\.probableWebURL, \.probableWebSearch]), !found.isEmpty else { return nil }
            return ClipboardPaste(isAddress: found.contains(\.probableWebURL), text: nil)
        }
        #endif
        return read(from: board).map { ClipboardPaste(isAddress: TypedURL.looksLikeURL($0), text: $0) }
    }

    /// The clipboard's text on one line, nil when it holds none.
    @MainActor static func read(from board: NSPasteboard? = nil) -> String? {
        PasteAndGo.line((board ?? .general).string(forType: .string))
    }
}
