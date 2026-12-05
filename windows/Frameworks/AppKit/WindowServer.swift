#if os(Windows)
import Foundation
import CoreGraphics
import WinHost
import WinSDK

/// Window server metadata in front-to-back order and primary-display, top-left points.
@MainActor public func CGWindowListCopyWindowInfo(_ options: CGWindowListOption,
                                                  _ relativeTo: CGWindowID) -> [[String: Any]]? {
    var windows: [CraDesktopWindowInfo] = []
    let ok = withUnsafeMutablePointer(to: &windows) { output in
        craVisitDesktopWindows({ context, info in
            guard let context, let info else { return }
            context.assumingMemoryBound(to: [CraDesktopWindowInfo].self).pointee.append(info.pointee)
        }, output)
    }
    guard ok != 0, let primary = NSScreen.screens.first(where: \.isPrimary) else { return nil }

    let above = options.contains(.optionOnScreenAboveWindow)
    let below = options.contains(.optionOnScreenBelowWindow)
    let including = options.contains(.optionIncludingWindow)
    let relative = windows.firstIndex { UInt(bitPattern: $0.handle) == relativeTo }
    if (above || below || including) && relative == nil { return [] }
    var owners: [UInt32: String] = [:]
    return windows.enumerated().compactMap { index, window -> [String: Any]? in
        if let relative, above || below || including {
            if index == relative && !including { return nil }
            if index < relative && !above { return nil }
            if index > relative && !below { return nil }
        }
        if (above || below || options.contains(.optionOnScreenOnly)) && window.onScreen == 0 { return nil }
        if options.contains(.excludeDesktopElements) && window.layer < 0 { return nil }
        guard let handle = window.handle?.assumingMemoryBound(to: HWND__.self),
              let screen = NSScreen.screen(for: handle) else { return nil }
        let top = screen.logicalPoint(fromNative: POINT(x: window.left, y: window.top))
        let bottom = screen.logicalPoint(fromNative: POINT(x: window.right, y: window.bottom))
        let frame = CGRect(x: top.x, y: primary.frame.maxY - top.y,
                           width: bottom.x - top.x, height: top.y - bottom.y)
        if owners[window.pid] == nil {
            let process = NSRunningApplication(processIdentifier: Int32(bitPattern: window.pid))
            owners[window.pid] = process?.executableURL?.deletingPathExtension().lastPathComponent ?? ""
        }
        return [kCGWindowNumber: Int(bitPattern: handle), kCGWindowOwnerPID: Int(window.pid),
                kCGWindowLayer: Int(window.layer), kCGWindowBounds: frame.dictionaryRepresentation, kCGWindowAlpha: window.alpha,
                kCGWindowSharingState: Int(window.shared), "kCGWindowIsOnscreen": window.onScreen != 0,
                "kCGWindowOwnerName": owners[window.pid] ?? ""]
    }
}
#endif
