#if os(Windows) || CRA_TEST_NATIVE_VIEWPORT_LAYOUT
import Foundation
#if os(macOS)
import CoreGraphics
#endif

struct NativeViewportBounds: Equatable {
    let x: Int32
    let y: Int32
    let width: Int32
    let height: Int32

    init?(rect: CGRect, windowHeight: CGFloat, scale: CGFloat) {
        guard scale.isFinite, scale > 0, windowHeight.isFinite else { return nil }
        guard rect.size.width > 0, rect.size.height > 0 else { return nil }
        let left = (rect.origin.x * scale).rounded(.down)
        let top = ((windowHeight - rect.origin.y - rect.size.height) * scale).rounded(.down)
        let right = ((rect.origin.x + rect.size.width) * scale).rounded(.up)
        let bottom = ((windowHeight - rect.origin.y) * scale).rounded(.up)
        guard let x = Int32(exactly: Double(left)), let y = Int32(exactly: Double(top)),
              let width = Int32(exactly: Double(right - left)), let height = Int32(exactly: Double(bottom - top)),
              width > 0, height > 0 else { return nil }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

enum NativeProfileFolder {
    static func leaf(for path: String, under root: URL) -> String? {
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        let leaf = url.lastPathComponent
        guard url.deletingLastPathComponent().path.caseInsensitiveCompare(root.path) == .orderedSame,
              !leaf.isEmpty, !leaf.utf16.contains(0) else { return nil }
        return leaf
    }
}
#endif
