import Foundation

extension StackedWindow {
    /// Decode the Windows projection of the window server's front-to-back list.
    public static func stack(from info: [[String: Any]]) -> [StackedWindow] {
        info.compactMap { window in
            guard let row = WindowCoverage.Listed(window), window["kCGWindowLayer"] is NSNumber else { return nil }
            return StackedWindow(number: row.number, pid: row.ownerPID, layer: row.layer, bounds: row.frame)
        }
    }
}

extension LittleWindowRaise {
    public static func othersOver(_ number: Int, in info: [[String: Any]],
                                  pid: Int32 = ProcessInfo.processInfo.processIdentifier) -> Int {
        othersOver(number, in: StackedWindow.stack(from: info), pid: pid)
    }
}
