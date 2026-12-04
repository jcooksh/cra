import Foundation
import WinSDK
import WinSDK.Controls.CommDlg

enum CraFilePicker {
    static func open(title: String, label: String, pattern: String) -> URL? {
        let titleUnits = Array(title.utf16) + [0]
        let filterUnits = Array("\(label)\0\(pattern)\0\0".utf16)
        var pathUnits = [UInt16](repeating: 0, count: 32_768)
        let selected = titleUnits.withUnsafeBufferPointer { titlePointer in
            filterUnits.withUnsafeBufferPointer { filterPointer in
                pathUnits.withUnsafeMutableBufferPointer { pathPointer in
                    var dialog = OPENFILENAMEW()
                    dialog.lStructSize = DWORD(MemoryLayout<OPENFILENAMEW>.size)
                    dialog.hwndOwner = GetActiveWindow()
                    dialog.lpstrTitle = titlePointer.baseAddress
                    dialog.lpstrFilter = filterPointer.baseAddress
                    dialog.lpstrFile = pathPointer.baseAddress
                    dialog.nMaxFile = DWORD(pathPointer.count)
                    dialog.Flags = DWORD(OFN_EXPLORER | OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR)
                    return GetOpenFileNameW(&dialog)
                }
            }
        }
        guard selected, let end = pathUnits.firstIndex(of: 0), end > 0 else { return nil }
        return URL(fileURLWithPath: String(decoding: pathUnits[..<end], as: UTF16.self))
    }
}
