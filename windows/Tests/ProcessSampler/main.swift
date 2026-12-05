import AppKit
import Foundation
import WinSDK

private enum CheckError: Error { case missingChild, wrongReading([PerfProcessReading]), missingReceipt }

private func launch(_ exe: URL, _ arguments: [String]) throws -> Process {
    let child = Process()
    child.executableURL = exe
    child.arguments = arguments
    var env = ProcessInfo.processInfo.environment
    let path = env.keys.first { $0.caseInsensitiveCompare("PATH") == .orderedSame } ?? "Path"
    env[path] = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path + ";" + (env[path] ?? "")
    child.environment = env
    try child.run()
    return child
}

private func helper(_ folder: URL, renderer: Bool) throws {
    var child: Process?
    if renderer {
        child = try launch(URL(fileURLWithPath: CommandLine.arguments[0]), ["--type=gpu-process", folder.path])
    } else {
        try String(GetCurrentProcessId()).write(to: folder.appendingPathComponent("gpu.pid"), atomically: true, encoding: .utf8)
    }
    let deadline = Date().addingTimeInterval(16)
    while Date() < deadline && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("done").path) {
        Thread.sleep(forTimeInterval: 0.05)
    }
    child?.waitUntilExit()
}

private func check() throws {
    guard let flag = CommandLine.arguments.firstIndex(of: "--result"), flag + 1 < CommandLine.arguments.count else {
        throw CheckError.missingReceipt
    }
    let receipt = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CraProcessSampler-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let exe = folder.appendingPathComponent("CraHost.exe")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: exe)
    let renderer = try launch(exe, ["--type=renderer", folder.path])
    defer {
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("done").path, contents: Data())
        if renderer.isRunning { renderer.waitUntilExit() }
    }
    let marker = folder.appendingPathComponent("gpu.pid")
    var gpu: Int32?
    let deadline = Date().addingTimeInterval(7)
    while gpu == nil && Date() < deadline {
        gpu = (try? String(contentsOf: marker, encoding: .utf8)).flatMap(Int32.init)
        if gpu == nil { Thread.sleep(forTimeInterval: 0.05) }
    }
    guard let gpu else { throw CheckError.missingChild }
    var sampler = PerfProcessSampler()
    let reads = sampler.read()
    let myPID = Int32(bitPattern: GetCurrentProcessId())
    guard let me = reads.first(where: { $0.pid == myPID }),
          me.kind == .browser, me.cpuNs != nil, (me.footprintBytes ?? 0) > 0,
          me.diskReadBytes != nil, me.diskWriteBytes != nil, me.wakeups == nil,
          reads.first(where: { $0.pid == renderer.processIdentifier })?.kind == .renderer,
          reads.first(where: { $0.pid == gpu })?.kind == .gpu else {
        throw CheckError.wrongReading(reads)
    }
    _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("done").path, contents: Data())
    renderer.waitUntilExit()
    let next = sampler.read()
    guard next.contains(where: { $0.pid == myPID && ($0.cpuNs ?? 0) >= (me.cpuNs ?? 0) }),
          !next.contains(where: { $0.pid == gpu || $0.pid == renderer.processIdentifier }) else { throw CheckError.wrongReading(next) }
    let result = ["PASS sampled browser CPU, private resident memory and Windows disk counters",
                  "PASS classified a live renderer child and GPU grandchild and removed both after exit",
                  "PASS framework integration finished"].joined(separator: "\n") + "\n"
    try result.write(to: receipt, atomically: true, encoding: .utf8)
    print(result)
}

private func fail(_ error: Error) -> Never {
    let failure = "FAIL \(error)\n"
    if let flag = CommandLine.arguments.firstIndex(of: "--result"), flag + 1 < CommandLine.arguments.count {
        try? failure.write(toFile: CommandLine.arguments[flag + 1], atomically: true, encoding: .utf8)
    }
    print(failure)
    exit(1)
}

@MainActor
private final class Checks: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 480),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    func applicationDidFinishLaunching(_ notification: Notification) {
        let title = "Checking Cra's Windows process measurements"
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 30, y: 40, width: 520, height: 30)
        window.contentView?.addSubview(label)
        guard PlatformWindow(window: window).open(title: title, maximized: true) else { exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) {
            guard let hwnd = self.window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
                  hwnd == GetForegroundWindow(), IsZoomed(hwnd),
                  MonitorFromWindow(hwnd, DWORD(MONITOR_DEFAULTTONULL)) ==
                    MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)) else { exit(1) }
            DispatchQueue.global().async {
                do { try check(); exit(0) } catch { fail(error) }
            }
        }
    }
}

do {
    if CommandLine.arguments.dropFirst().first?.hasPrefix("--type=") == true {
        try helper(URL(fileURLWithPath: CommandLine.arguments.last!), renderer: CommandLine.arguments[1] == "--type=renderer")
    } else {
        MainActor.assumeIsolated {
            let checks = Checks()
            NSApplication.shared.delegate = checks
            NSApplication.shared.run()
        }
    }
} catch { fail(error) }
