import Foundation
import WinSDK
import ucrt

// Require a drive-rooted path or UNC server/share. Windows also accepts drive-
// relative and current-volume-rooted paths, which depend on process state.
func isFullyQualified(_ path: String) -> Bool {
    let normalized = path.replacingOccurrences(of: "/", with: "\\")
    if normalized.hasPrefix("\\\\") {
        let components = normalized.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
        return components.count >= 2 && !components[0].isEmpty && !components[1].isEmpty &&
            components[0] != "?" && components[0] != "."
    }
    let prefix = Array(normalized.utf8.prefix(3))
    guard prefix.count == 3 else { return false }
    return ((65...90).contains(prefix[0]) || (97...122).contains(prefix[0])) &&
        prefix[1] == 58 && prefix[2] == 92
}

// Chromium's launcher passes the caller's extension origin first and the
// parent window second. This helper only accepts the bundled filter protocol.
let arguments = CommandLine.arguments
let windowArgument = "--parent-window="
let rulesArgument = "--cra-rules-dir="
guard arguments.count == 4, arguments[1] == ChromiumFilterMessageHost.origin,
      arguments[2].hasPrefix(windowArgument),
      Int(arguments[2].dropFirst(windowArgument.count)) != nil,
      GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_PIPE,
      GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_PIPE,
      arguments[3].hasPrefix(rulesArgument) else { exit(1) }

let directory = String(arguments[3].dropFirst(rulesArgument.count))
guard !directory.utf16.contains(0),
      isFullyQualified(directory),
      _setmode(0, _O_BINARY) != -1, _setmode(1, _O_BINARY) != -1 else { exit(1) }

let rules = URL(fileURLWithPath: directory, isDirectory: true)
var isDirectory: ObjCBool = false
guard rules.lastPathComponent == "NetworkFilters",
      FileManager.default.fileExists(atPath: rules.path, isDirectory: &isDirectory),
      isDirectory.boolValue else { exit(1) }
ChromiumFilterMessageHost.watch(directory: rules)
