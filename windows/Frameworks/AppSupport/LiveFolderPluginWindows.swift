#if os(Windows)
import CraCore
import Dispatch
import Foundation

public enum LiveFolderPluginProcess {
    public static func invoke(
        executable: URL,
        script: String,
        method: String,
        input: Data,
        origins: [LiveFolderSessionOrigin],
        timeout: TimeInterval = 30,
        fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse
    ) throws -> Data {
        let process = Process()
        let incoming = Pipe()
        let outgoing = Pipe()
        process.executableURL = executable
        process.standardInput = incoming
        process.standardOutput = outgoing
        process.standardError = FileHandle.nullDevice

        let inputObject = try JSONSerialization.jsonObject(with: input, options: [.fragmentsAllowed])
        let invocation = try JSONSerialization.data(
            withJSONObject: ["script": script, "method": method, "input": inputObject]
        )

        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? incoming.fileHandleForWriting.close()
            try? outgoing.fileHandleForReading.close()
        }

        try incoming.fileHandleForWriting.write(contentsOf: invocation + Data([10]))
        var buffer = Data()
        var requests = 0
        while true {
            while !buffer.contains(10) {
                let chunk = try outgoing.fileHandleForReading.read(upToCount: 4096) ?? Data()
                guard !chunk.isEmpty else {
                    throw failure("Plugin stopped before returning a result (crash or timeout)")
                }
                buffer.append(chunk)
                guard buffer.count <= 8 * 1024 * 1024 else {
                    throw failure("Plugin message exceeds the size limit")
                }
            }
            let end = buffer.firstIndex(of: 10)!
            let line = buffer.subdata(in: buffer.startIndex..<end)
            buffer.removeSubrange(buffer.startIndex...end)
            guard let message = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let type = message["type"] as? String else {
                throw failure("Invalid plugin message")
            }
            switch type {
            case "result":
                guard let json = message["json"] as? String else {
                    throw failure("Missing plugin result")
                }
                let data = Data(json.utf8)
                _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                return data
            case "error":
                throw LiveFolderPluginError.pluginFailed(
                    message["message"] as? String ?? "Plugin failed",
                    message["state"] as? [String: String] ?? [:]
                )
            case "fetch":
                requests += 1
                guard requests <= 200, let json = message["request"] as? String else {
                    throw failure("Invalid plugin request")
                }
                let request = try JSONDecoder().decode(LiveFolderPluginRequest.self, from: Data(json.utf8))
                guard let url = URL(string: request.url), origins.contains(where: { $0.permits(url) }) else {
                    throw failure("Plugin requested an origin without permission")
                }
                let blockedHeaders = Set(["cookie", "authorization", "proxy-authorization", "host", "origin", "referer"])
                guard (request.headers ?? [:]).allSatisfy({ key, value in
                    !blockedHeaders.contains(key.lowercased()) && !key.contains("\r") && !key.contains("\n")
                        && !value.contains("\r") && !value.contains("\n")
                }) else {
                    throw failure("Plugin supplied a restricted request header")
                }
                let response = try fetch(request)
                guard response.body.utf8.count <= 4 * 1024 * 1024 else {
                    throw failure("Session response exceeds the size limit")
                }
                guard let final = URL(string: response.url), origins.contains(where: { $0.permits(final) }) else {
                    throw failure("Session response is outside the permitted origins")
                }
                try incoming.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(response) + Data([10]))
            default:
                throw failure("Unknown plugin message")
            }
        }
    }

    private static func failure(_ message: String) -> LiveFolderPluginError {
        .executionFailed(message)
    }
}

public final class LiveFolderPluginArchive: Sendable {
    public let package: LiveFolderPluginPackage
    private let temporaryDirectory: URL

    private struct Entry {
        let name: String
        let size: Int
        let compressedSize: Int
        let method: Int
        let localHeaderOffset: Int
    }

    public init(url: URL) throws {
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 10 * 1024 * 1024 + 1) ?? Data()
            guard data.count <= 10 * 1024 * 1024 else {
                throw Self.failure("Plugin ZIP exceeds 10 MiB")
            }
            let entries = try Self.entries(data)
            let archive = temporary.appendingPathComponent("package.zip")
            try data.write(to: archive)
            let contents = temporary.appendingPathComponent("contents", isDirectory: true)
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            for entry in entries where !entry.name.hasSuffix("/") {
                let output = try Self.extract(entry, from: data, archive: archive)
                let target = contents.appendingPathComponent(entry.name)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try output.write(to: target, options: .withoutOverwriting)
            }
            let manifests = entries.filter {
                $0.name == "manifest.json"
                    || ($0.name.split(separator: "/").count == 2 && $0.name.hasSuffix("/manifest.json"))
            }
            guard manifests.count == 1 else {
                throw Self.failure("ZIP must contain one plugin with manifest.json at its root or inside one folder")
            }
            package = try LiveFolderPluginPackage(
                directory: contents.appendingPathComponent(manifests[0].name).deletingLastPathComponent()
            )
            temporaryDirectory = temporary
        } catch {
            try? fm.removeItem(at: temporary)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private static func failure(_ message: String) -> LiveFolderPluginError {
        .invalidManifest(message)
    }

    private static func entries(_ data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        func number(_ offset: Int, _ count: Int) throws -> Int {
            guard offset >= 0, offset + count <= bytes.count else { throw failure("Truncated plugin ZIP") }
            return (0..<count).reduce(0) { $0 | (Int(bytes[offset + $1]) << (8 * $1)) }
        }
        guard bytes.count >= 22 else { throw failure("Invalid plugin ZIP") }
        var end: Int?
        for offset in stride(from: bytes.count - 22, through: max(0, bytes.count - 65557), by: -1) {
            if try number(offset, 4) == 0x06054b50,
               try offset + 22 + number(offset + 20, 2) == bytes.count {
                end = offset
                break
            }
        }
        guard let end,
              try number(end + 4, 2) == 0,
              try number(end + 6, 2) == 0,
              try number(end + 8, 2) == number(end + 10, 2) else {
            throw failure("Unsupported plugin ZIP")
        }
        let count = try number(end + 10, 2)
        guard count > 0, count <= 100 else {
            throw failure("Plugin ZIP must contain between 1 and 100 entries")
        }
        var offset = try number(end + 16, 4)
        guard try offset + number(end + 12, 4) == end else {
            throw failure("Invalid ZIP directory")
        }
        var result: [Entry] = []
        var names = Set<String>()
        var total = 0
        for _ in 0..<count {
            guard try number(offset, 4) == 0x02014b50,
                  try number(offset + 8, 2) & 1 == 0,
                  try [0, 8].contains(number(offset + 10, 2)),
                  try number(offset + 34, 2) == 0 else {
                throw failure("Encrypted or unsupported ZIP entry")
            }
            let method = try number(offset + 10, 2)
            let compressedSize = try number(offset + 20, 4)
            let size = try number(offset + 24, 4)
            let length = try number(offset + 28, 2)
            let localHeaderOffset = try number(offset + 42, 4)
            let next = try offset + 46 + length + number(offset + 30, 2) + number(offset + 32, 2)
            guard next <= end,
                  let name = String(bytes: bytes[(offset + 46)..<(offset + 46 + length)], encoding: .utf8) else {
                throw failure("Invalid ZIP entry name")
            }
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            let path = name.hasSuffix("/") ? Array(parts.dropLast()) : parts
            guard !path.isEmpty,
                  path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix("-") }),
                  !name.contains(where: { "\\:*?[]".contains($0) || $0.asciiValue.map { $0 < 32 || $0 == 127 } == true }),
                  names.insert(name.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()).inserted else {
                throw failure("Unsafe or duplicate ZIP entry: \(name)")
            }
            let kind = try (number(offset + 38, 4) >> 16) & 0xf000
            guard kind == 0 || kind == (name.hasSuffix("/") ? 0x4000 : 0x8000) else {
                throw failure("ZIP links and special files are not allowed")
            }
            total += size
            guard size <= 4 * 1024 * 1024, total <= 20 * 1024 * 1024 else {
                throw failure("Expanded plugin ZIP is too large")
            }
            result.append(Entry(
                name: name,
                size: size,
                compressedSize: compressedSize,
                method: method,
                localHeaderOffset: localHeaderOffset
            ))
            offset = next
        }
        guard offset == end else { throw failure("Invalid ZIP directory size") }
        return result
    }

    private static func extract(_ entry: Entry, from data: Data, archive: URL) throws -> Data {
        if entry.method == 0 {
            let bytes = [UInt8](data)
            let base = entry.localHeaderOffset
            guard base >= 0, base + 30 <= bytes.count else {
                throw failure("Truncated ZIP local header")
            }
            let signature = (0..<4).reduce(0) { $0 | (Int(bytes[base + $1]) << (8 * $1)) }
            guard signature == 0x04034b50 else {
                throw failure("Invalid ZIP local header")
            }
            let nameLength = Int(bytes[base + 26]) | (Int(bytes[base + 27]) << 8)
            let extraLength = Int(bytes[base + 28]) | (Int(bytes[base + 29]) << 8)
            let start = base + 30 + nameLength + extraLength
            guard entry.compressedSize == entry.size, start + entry.size <= bytes.count else {
                throw failure("ZIP entry exceeds its declared size")
            }
            return Data(bytes[start..<(start + entry.size)])
        }

        let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        let tarExecutable = URL(fileURLWithPath: systemRoot)
            .appendingPathComponent("System32")
            .appendingPathComponent("tar.exe")

        let process = Process()
        let pipe = Pipe()
        process.executableURL = tarExecutable
        process.arguments = ["-x", "-O", "-f", archive.path, "--", entry.name]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
        defer {
            watchdog.cancel()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            try? pipe.fileHandleForReading.close()
        }
        var output = Data()
        while true {
            let chunk = try pipe.fileHandleForReading.read(
                upToCount: min(65536, entry.size + 1 - output.count)
            ) ?? Data()
            if chunk.isEmpty { break }
            output.append(chunk)
            guard output.count <= entry.size else {
                throw failure("ZIP entry exceeds its declared size")
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, output.count == entry.size else {
            throw failure("Could not unpack ZIP entry: \(entry.name)")
        }
        return output
    }
}
#endif
