#if os(Windows)
import Dispatch
import Foundation
import WinHost

public extension NSWorkspace {
    private static let explorerQueue = DispatchQueue(label: "Cra.AppKit.Explorer")

    /// Reveals existing filesystem items, grouped by their parent in Explorer.
    func activateFileViewerSelecting(_ fileURLs: [URL]) {
        var offsets: [Int] = []
        var paths: [UInt16] = []
        for url in fileURLs {
            guard let path = WindowsFilePath.nativePath(url) else { continue }
            offsets.append(paths.count)
            paths.append(contentsOf: path.utf16)
            paths.append(0)
        }
        guard !offsets.isEmpty else { return }
        // Explorer can resolve slow or unavailable network folders while
        // parsing item IDs. Keep that work off the application's UI thread.
        Self.explorerQueue.async { [paths, offsets] in
            paths.withUnsafeBufferPointer { storage in
                guard let first = storage.baseAddress else { return }
                let entries: [UnsafePointer<UInt16>?] = offsets.map { first.advanced(by: $0) }
                entries.withUnsafeBufferPointer { craWorkspaceReveal($0.baseAddress, $0.count) }
            }
        }
    }

    /// Asks Windows to open an approved URL using the current shell association.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard let target = Self.workspaceTarget(url) else { return false }
        return Array(target.utf16).withUnsafeBufferPointer {
            craWorkspaceOpen($0.baseAddress, $0.count, url.isFileURL ? 1 : 0) != 0
        }
    }

    /// Returns the local executable exposed by the current Windows association.
    func urlForApplication(toOpen url: URL) -> URL? {
        guard let target = Self.workspaceTarget(url) else { return nil }
        var executable = [UInt16](repeating: 0, count: 32768)
        let capacity = UInt32(executable.count)
        let found = Array(target.utf16).withUnsafeBufferPointer {
            craWorkspaceApplication($0.baseAddress, $0.count, url.isFileURL ? 1 : 0, &executable, capacity) != 0
        }
        guard found else { return nil }
        return URL(fileURLWithPath: String(decodingCString: executable, as: UTF16.self), isDirectory: false)
    }

    /// Includes the installed launcher paired with a running Cra host.
    func isCurrentApplication(at url: URL) -> Bool {
        guard let path = WindowsFilePath.nativePath(url) else { return false }
        return Array(path.utf16).withUnsafeBufferPointer {
            craWorkspaceIsCurrentApplication($0.baseAddress, $0.count) != 0
        }
    }

    private static func workspaceTarget(_ url: URL) -> String? {
        if url.isFileURL { return WindowsFilePath.nativePath(url) }
        guard url.scheme != nil, let decoded = url.absoluteString.removingPercentEncoding,
              !decoded.utf16.contains(0) else { return nil }
        return url.absoluteString
    }
}
#endif
