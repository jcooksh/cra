import Foundation
import WinSDK
import ucrt

/// Only the test fixture sets a data directory. Production code chooses its own path.
func checkOriginalPersistence() throws -> [(Bool, String)] {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent("CraProfileTest-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: scratch) }
    let profile = scratch.appendingPathComponent("actual", isDirectory: true)
    let link = scratch.appendingPathComponent("linked", isDirectory: true)
    try files.createDirectory(at: profile, withIntermediateDirectories: false)
    let createJunction = Process()
    let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
    createJunction.executableURL = URL(fileURLWithPath: systemRoot)
        .appendingPathComponent("System32/WindowsPowerShell/v1.0/powershell.exe")
    createJunction.arguments = ["-NoProfile", "-NonInteractive", "-Command",
        "$ErrorActionPreference='Stop'; New-Item -ItemType Junction -Path $env:CRA_TEST_LINK -Target $env:CRA_TEST_TARGET | Out-Null"]
    var environment = ProcessInfo.processInfo.environment
    environment["CRA_TEST_LINK"] = link.path
    environment["CRA_TEST_TARGET"] = profile.path
    createJunction.environment = environment
    try createJunction.run()
    createJunction.waitUntilExit()
    guard createJunction.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    let configured = link.path.withCString(encodedAs: UTF16.self) { value in
        "CRA_DATA_DIR".withCString(encodedAs: UTF16.self) { key in
            _wputenv_s(key, value) == 0 && SetEnvironmentVariableW(key, value)
        }
    }
    guard configured, AppPaths.supportDir.standardizedFileURL.path.compare(
        profile.standardizedFileURL.path, options: .caseInsensitive) == .orderedSame else {
        throw CocoaError(.fileWriteNoPermission)
    }

    Perf.launch()
    let store = JSONStore<[String]>("pinned.json")
    let first = ["Space 一", "https://example.test/first"]
    let second = ["Space 二", "https://example.test/second"]
    store.saveNow(first)
    store.save(["pending"], delay: 60)
    store.save(second, delay: 60)
    store.flush()
    let reopened = JSONStore<[String]>("pinned.json")
    let backup = try JSONDecoder().decode([String].self, from: Data(contentsOf: store.url.appendingPathExtension("bak")))
    let reopenedValue = reopened.load { [] }
    let bytes = Data("unreadable fixture".utf8)
    try bytes.write(to: reopened.url)
    let beforeFault = CraLog.faultCount
    let fallback = reopened.load { ["fresh"] }
    let preserved = try Data(contentsOf: store.url.appendingPathExtension("corrupt"))

    return [
        (files.fileExists(atPath: profile.appendingPathComponent("pinned.json.corrupt").path),
         "original AppPaths and JSONStore used the resolved NTFS junction target for the profile"),
        (reopenedValue == second && backup == first, "original JSONStore restored newest data and retained the previous version after a queued save"),
        (fallback == ["fresh"] && preserved == bytes && CraLog.faultCount == beforeFault + 1, "original JSONStore quarantined damaged data, preserved its bytes and reported the fault")
    ]
}
