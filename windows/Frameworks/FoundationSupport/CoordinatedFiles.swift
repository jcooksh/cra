import Foundation
import WinSDK

/// All cooperating Cra processes serialize replacement of a logical inbox URL
/// through the same named kernel mutex, including when the target does not exist yet.
final class NSFileCoordinator {
    struct WritingOptions: OptionSet {
        let rawValue: UInt
        init(rawValue: UInt) { self.rawValue = rawValue }
    }

    func coordinate(writingItemAt url: URL, options: WritingOptions, error: inout NSError?,
                    byAccessor work: (URL) -> Void) {
        guard options.isEmpty else { error = CocoaError(.featureUnsupported) as NSError; return }
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
            .standardizedFileURL.path.lowercased()
        let hash = path.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let name = Array("Local\\Cra-NSFileCoordinator-\(String(hash, radix: 16))".utf16) + [0]
        guard let mutex = name.withUnsafeBufferPointer({ CreateMutexW(nil, false, $0.baseAddress) }) else {
            error = NSError(domain: "Win32", code: Int(GetLastError()))
            return
        }
        defer { CloseHandle(mutex) }
        let wait = WaitForSingleObject(mutex, INFINITE)
        guard wait == WAIT_OBJECT_0 || wait == UInt32(0x80) /* WAIT_ABANDONED */ else {
            error = NSError(domain: "Win32", code: Int(GetLastError()))
            return
        }
        defer { ReleaseMutex(mutex) }
        work(url)
    }
}
