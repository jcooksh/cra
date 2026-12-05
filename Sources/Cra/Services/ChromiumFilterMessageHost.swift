import Dispatch
import Foundation
#if os(macOS)
import Darwin
#elseif os(Windows)
import ucrt
#endif

/// The bundled filter extension's native stdio connection. The host sends
/// local rules and accepts only acknowledgements for an outstanding revision.
enum ChromiumFilterMessageHost {
    static let extensionID = "nddccjlgchhhajchaphmkffkclfmcemb"
    static let origin = "chrome-extension://" + extensionID + "/"

    static func watch(directory dir: URL) -> Never {
        #if os(macOS)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { exit(1) }
        #endif
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        let queue = DispatchQueue(label: "dk.kildahl.cra.filter-notifications")
        #if os(Windows)
        // The publisher replaces revision.json atomically. A timer watches
        // changes to that filename rather than holding a replaced file open.
        let events = DispatchSource.makeTimerSource(queue: queue)
        events.schedule(deadline: .now(), repeating: .milliseconds(250), leeway: .milliseconds(50))
        #else
        let events = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
        #endif
        let pending = DispatchSource.makeTimerSource(queue: queue)
        var last = Data()
        var awaiting: String?
        func send(_ payload: Data) {
            var size = UInt32(payload.count).littleEndian
            do {
                try output.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) } + payload)
            } catch { exit(0) }
        }
        // A message from a native host is limited to 1 MiB. Read one atomic
        // file version, in chunks small enough even after Base64 encoding.
        func sendSnapshot(_ revision: String) {
            do {
                let file = try FileHandle(forReadingFrom: dir.appendingPathComponent("rules.json"))
                defer { try? file.close() }
                while let chunk = try file.read(upToCount: 384 * 1024), !chunk.isEmpty {
                    send(try JSONEncoder().encode(["id": revision, "chunk": chunk.base64EncodedString()]))
                }
                send(try JSONEncoder().encode(["id": revision, "done": "1"]))
            } catch {
                send(Data("{\"id\":\"\(revision)\",\"error\":true}".utf8))
            }
        }
        func notify() {
            guard let contents = try? Data(contentsOf: dir.appendingPathComponent("revision.json")),
                  contents != last,
                  let revision = (try? JSONDecoder().decode([String: String].self, from: contents))?["revision"],
                  UUID(uuidString: revision) != nil else { return }
            last = contents
            awaiting = revision
            send(contents)
            sendSnapshot(revision)
            // A newly started background worker can defer promise continuations
            // until its next port event. Wake it only while this update is pending.
            pending.schedule(deadline: .now() + 1, repeating: 1)
        }
        pending.setEventHandler { send(Data("{}".utf8)) }
        pending.resume()
        events.setEventHandler { notify() }
        events.resume()
        queue.async(execute: DispatchWorkItem(block: notify))
        // The helper reports the outcome of Chromium’s atomic update.
        func read(_ length: Int) -> Data? {
            var data = Data()
            while data.count < length {
                guard let chunk = try? input.read(upToCount: length - data.count), !chunk.isEmpty else { return nil }
                data.append(chunk)
            }
            return data
        }
        while let header = read(4) {
            let size = header.enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
            guard (1...256).contains(size), let payload = read(size) else { break }
            guard let reply = try? JSONDecoder().decode([String: String].self, from: payload), reply.count == 1,
                  let (status, revision) = reply.first, UUID(uuidString: revision) != nil else { continue }
            switch status {
            case "applied", "failed":
                queue.sync {
                    guard awaiting == revision else { return }
                    pending.schedule(deadline: .distantFuture)
                    awaiting = nil
                    try? Data(revision.utf8).write(to: dir.appendingPathComponent(status), options: .atomic)
                }
            default: continue
            }
        }
        exit(0)
    }
}
