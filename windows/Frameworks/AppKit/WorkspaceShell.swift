#if os(Windows)
import CraDrawing
import Dispatch
import UniformTypeIdentifiers
import Foundation
import WinHost

public extension NSWorkspace {
    final class OpenConfiguration: NSObject {
        public var activates = true
        public var hides = false
        public var hidesOthers = false
        public var addsToRecentItems = true
        public var createsNewApplicationInstance = false
        public var arguments: [String] = []
        public var environment: [String: String] = [:]

        public override init() { super.init() }
    }

    private static let explorerQueue = DispatchQueue(label: "Cra.AppKit.Explorer")

    func open(_ urls: [URL], withApplicationAt applicationURL: URL, configuration: OpenConfiguration,
              completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        var opened = false
        for url in urls {
            if open(url) { opened = true }
        }
        completionHandler?(nil, opened ? nil : CocoaError(.fileNoSuchFile))
    }

    func openApplication(at applicationURL: URL, configuration: OpenConfiguration,
                         completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        let opened = open(applicationURL)
        completionHandler?(nil, opened ? nil : CocoaError(.fileNoSuchFile))
    }

    func icon(forFile path: String) -> NSImage {
        let url = URL(fileURLWithPath: path)
        let nativePath = WindowsFilePath.nativePath(url) ?? ""
        return Self.shellIcon(named: nativePath, typeOnly: false, directory: url.hasDirectoryPath)
    }

    func icon(for type: UTType) -> NSImage {
        let folder = type.conforms(to: .folder)
        let name = type.preferredFilenameExtension.map { "file." + $0 } ?? "file"
        return Self.shellIcon(named: name, typeOnly: true, directory: folder)
    }

    private static func shellIcon(named name: String, typeOnly: Bool, directory: Bool) -> NSImage {
        let icon = Array(name.utf16).withUnsafeBufferPointer {
            craWorkspaceCopyIcon($0.baseAddress, $0.count, typeOnly ? 1 : 0, directory ? 1 : 0)
        }
        if let icon {
            defer { craDestroyWindowIcon(icon) }
            var pixels = CraImagePixels()
            if craCopyWindowsIcon(icon, &pixels) != 0, let image = NSImage(bitmap: pixels) {
                image.size = NSSize(width: 32, height: 32)
                return image
            }
        }
        // AppKit's API is nonoptional, including when the shell has no image list.
        return NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(NSColor.secondaryLabelColor.cgColor)
            context.fill(rect.insetBy(dx: rect.width / 5, dy: rect.height / 10))
            return true
        }
    }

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

    /// Sends local files to the Windows Recycle Bin on the Explorer queue.
    func recycle(_ urls: [URL], completionHandler: (([URL: URL], Error?) -> Void)? = nil) {
        Self.explorerQueue.async {
            var recycled: [URL: URL] = [:]
            var firstError: Error?
            var attempted: Set<URL> = []
            for url in urls where attempted.insert(url.standardizedFileURL).inserted {
                guard let path = WindowsFilePath.nativePath(url) else {
                    if firstError == nil { firstError = CocoaError(.fileWriteUnsupportedScheme) }
                    continue
                }
                var destination: URL?
                let status = Array(path.utf16).withUnsafeBufferPointer { path in
                    withUnsafeMutablePointer(to: &destination) { destination in
                        craWorkspaceRecycle(path.baseAddress, path.count, destination) { context, name in
                            guard let context, let name else { return }
                            context.assumingMemoryBound(to: URL?.self).pointee =
                                URL(fileURLWithPath: String(decodingCString: name, as: UTF16.self))
                        }
                    }
                }
                if status < 0 {
                    if firstError == nil {
                        firstError = NSError(domain: "NSWin32ErrorDomain", code: Int(status),
                                             userInfo: [NSURLErrorKey: url])
                    }
                } else if let destination {
                    recycled[url] = destination
                }
            }
            completionHandler?(recycled, firstError)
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
