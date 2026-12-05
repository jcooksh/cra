#if os(Windows)
import Foundation
import UniformTypeIdentifiers
import WinHost

public extension NSApplication {
    enum ModalResponse: Int, Sendable {
        case cancel = 0
        case OK = 1
    }
}

@MainActor
public class NSSavePanel: NSObject {
    public var title = ""
    public var message = ""
    public var prompt = ""
    public var directoryURL: URL?
    public var nameFieldStringValue = ""
    public var allowedContentTypes: [UTType] = []
    public var url: URL? { selection.first }
    fileprivate private(set) var selection: [URL] = []
    fileprivate var selectionMode: CraFileDialogMode? { CraSaveFile }
    fileprivate var isMultiple: Bool { false }

    private static var displaying = false

    public func runModal() -> NSApplication.ModalResponse {
        run(owner: nil)
    }

    public func begin(completionHandler: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        DispatchQueue.main.async { completionHandler(self.run(owner: nil)) }
    }

    public func beginSheetModal(for window: NSWindow,
                                completionHandler: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        DispatchQueue.main.async {
            guard window.isVisible, let owner = window.nativeWindowHandle else {
                self.selection = []
                completionHandler(.cancel)
                return
            }
            completionHandler(self.run(owner: owner))
        }
    }

    private func run(owner: UnsafeMutableRawPointer?) -> NSApplication.ModalResponse {
        selection = []
        guard !Self.displaying, let mode = selectionMode else { return .cancel }
        Self.displaying = true
        defer { Self.displaying = false }

        let preferred = allowedContentTypes.first?.preferredFilenameExtension ?? ""
        let extensions = allowedContentTypes.contains(.data) ? [] : allowedContentTypes.flatMap(\.filenameExtensions)
        let patterns = Set(extensions).sorted().map { "*." + $0 }.joined(separator: ";")
        let folder = directoryURL.flatMap { $0.isFileURL ? Self.nativePath($0.path) : nil } ?? ""
        var selected: [URL] = []
        let completed = folder.withUTF16CString { folder in
            nameFieldStringValue.withUTF16CString { name in
                title.withUTF16CString { title in
                    message.withUTF16CString { message in
                        prompt.withUTF16CString { prompt in
                            patterns.withUTF16CString { patterns in
                                preferred.withUTF16CString { preferred in
                                    var config = CraFileDialog(owner: owner, folder: folder, name: name,
                                                               title: title, message: message, prompt: prompt,
                                                               patterns: patterns, extension: preferred,
                                                               mode: mode, multiple: isMultiple ? 1 : 0)
                                    return withUnsafeMutablePointer(to: &selected) {
                                        craRunFileDialog(&config, Self.receivePath, UnsafeMutableRawPointer($0)) != 0
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        guard completed, !selected.isEmpty else { return .cancel }
        if mode != CraSaveFile, !extensions.isEmpty {
            let accepted = Set(extensions)
            guard selected.allSatisfy({ $0.hasDirectoryPath || accepted.contains($0.pathExtension.lowercased()) }) else {
                return .cancel
            }
        }
        selection = selected
        return .OK
    }

    private static let receivePath: CraFileDialogPath = { context, path, directory in
        guard let context, let path else { return }
        let url = URL(fileURLWithPath: String(decodingCString: path, as: UTF16.self), isDirectory: directory != 0)
        context.assumingMemoryBound(to: [URL].self).pointee.append(url)
    }

    private static func nativePath(_ path: String) -> String {
        var separators = path.replacingOccurrences(of: "/", with: "\\")
        if separators.first == "\\", separators.dropFirst().dropFirst().first == ":" {
            separators.removeFirst()
        }
        return separators
    }
}

@MainActor
public final class NSOpenPanel: NSSavePanel {
    public var canChooseFiles = true
    public var canChooseDirectories = false
    public var allowsMultipleSelection = false
    public var urls: [URL] { selection }

    fileprivate override var selectionMode: CraFileDialogMode? {
        switch (canChooseFiles, canChooseDirectories) {
        case (true, false): return CraOpenFiles
        case (false, true): return CraOpenFolders
        case (true, true): return CraOpenFilesOrFolders
        case (false, false): return nil
        }
    }

    fileprivate override var isMultiple: Bool { allowsMultipleSelection }
}

private extension String {
    func withUTF16CString<Result>(_ body: (UnsafePointer<UInt16>?) -> Result) -> Result {
        var units = Array(utf16)
        guard !units.contains(0) else { return body(nil) }
        units.append(0)
        return units.withUnsafeBufferPointer { body($0.baseAddress) }
    }
}
#endif
