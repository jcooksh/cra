import AppKit
import Foundation
import UniformTypeIdentifiers
import WinSDK

struct Checks {
    private static let sample = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8AAQg0AD3oDfnfpf5cAAAAASUVORK5CYII=")!
    private let custom = NSPasteboard.PasteboardType("dk.kildahl.cra.clipboard-check")
    private let text = "Café 🦊"
    private var results: [String] = []

    mutating func expect(_ condition: Bool, _ description: String) {
        let result = (condition ? "PASS " : "FAIL ") + description
        results.append(result)
        print(result)
    }

    var passed: Bool { results.allSatisfy { $0.hasPrefix("PASS ") } }

    mutating func namedBoard() {
        let name = NSPasteboard.Name("Cra Object Clipboard Fixture")
        let board = NSPasteboard(name: name)
        let second = NSPasteboard(name: name)
        let note = NSPasteboardItem()
        note.setString("first", forType: .string)
        note.setData(Data([0, 12, 0, 18, 22]), forType: custom)
        let web = URL(string: "https://example.test/fox?q=1")!
        expect(board.writeObjects([note, web as NSURL, text as NSString]), "named board accepts an ordered mixed object list")
        let items = second.pasteboardItems ?? []
        expect(items.count == 3 && items.first?.data(forType: custom) == Data([0, 12, 0, 18, 22]) &&
               items.last?.string(forType: .string) == text, "independent board reads exact item order and custom bytes")
        expect((second.readObjects(forClasses: [NSURL.self]) as? [URL]) == [web],
               "original NSURL object bridge returns Swift URLs")
        items.first?.setString("snapshot", forType: .string)
        expect(second.string(forType: .string) == "first", "pasteboard items are independent snapshots")
        board.releaseGlobally()
        expect(NSPasteboard(name: name).pasteboardItems == nil, "named release clears the shared board")
    }

    mutating func nativeBoard() {
        var name = [WCHAR](repeating: 0, count: 260)
        var length: DWORD = 0
        let known = GetUserObjectInformationW(GetProcessWindowStation(), UOI_NAME, &name, DWORD(name.count * 2), &length)
        guard known, String(decoding: name.prefix { $0 != 0 }, as: UTF16.self).hasPrefix("Service-0x"),
              CountClipboardFormats() == 0 else {
            expect(false, "refusing to write an occupied or interactive clipboard")
            return
        }
        let board = NSPasteboard.general
        defer { board.clearContents() }
        let png = URL(fileURLWithPath: #"C:\Temp\Cra 🦊.png"#)
        let pdf = URL(fileURLWithPath: #"C:\Temp\Cra Notes.pdf"#)
        let web = URL(string: "https://example.test/fox")!
        let note = NSPasteboardItem()
        note.setString(text, forType: .string)
        note.setData(Data([7, 0, 8]), forType: custom)
        expect(board.writeObjects([note, web as NSURL, png as NSURL, pdf as NSURL]),
               "Win32 object write accepts mixed text, URL and file items")
        expect(IsClipboardFormatAvailable(UINT(CF_UNICODETEXT)) &&
               IsClipboardFormatAvailable(RegisterClipboardFormatW(Array("UniformResourceLocatorW".utf16) + [0])) &&
               IsClipboardFormatAvailable(UINT(CF_HDROP)),
               "external Windows callers see Unicode text, Internet URL and shell file formats")
        expect(board.pasteboardItems?.count == 4 && board.pasteboardItems?.first?.data(forType: custom) == Data([7, 0, 8]),
               "general board retains item boundaries and custom data")
        expect((board.readObjects(forClasses: [NSURL.self]) as? [URL]) == [web, png, pdf],
               "URL objects retain their original order")
        let images = board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]
        ]) as? [URL]
        expect(images == [png], "original Easel filters clipboard file objects by image conformance")
        expect(board.setString("changed", forType: .string) && board.pasteboardItems?.count == 4 &&
               board.pasteboardItems?.first?.string(forType: .string) == "changed",
               "typed updates preserve the remaining object list")

        // Independently read the Win32 shell list written by the object bridge.
        guard OpenClipboard(nil) else { expect(false, "open clipboard for native shell check"); return }
        let nativeCount = GetClipboardData(UINT(CF_HDROP)).map {
            DragQueryFileW(unsafeBitCast($0, to: HDROP.self), UINT.max, nil, 0)
        }
        CloseClipboard()
        expect(nativeCount == 2, "Win32 DragQueryFile reads both native file entries")
        var header = DROPFILES()
        header.pFiles = DWORD(MemoryLayout<DROPFILES>.size)
        header.fWide = true
        let list = Array("C:\\Proof\\Native é 🦊.png\0C:\\Proof\\Native.pdf\0\0".utf16)
        let nativeFiles = withUnsafeBytes(of: &header) { Data($0) } + list.withUnsafeBytes { Data($0) }
        expect(Self.publishNative(UINT(CF_HDROP), nativeFiles) &&
               (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.count == 2 &&
               board.pasteboardItems?.last?.types == [.fileURL],
               "reads native CF_HDROP from an independent Windows producer")

        guard let image = NSImage(data: Self.sample) else { expect(false, "decode fixture PNG via WIC"); return }
        expect(board.writeObjects([image, png as NSURL]) && board.pasteboardItems?.count == 2 &&
               NSImage(pasteboard: board)?.size == NSSize(width: 2, height: 1),
               "original image copy and paste retain both bitmap and file items")
        expect(IsClipboardFormatAvailable(RegisterClipboardFormatW(Array("PNG".utf16) + [0])) &&
               IsClipboardFormatAvailable(UINT(CF_DIB)),
               "native image copy publishes PNG plus a Windows bitmap fallback")

        var bitmap = BITMAPINFOHEADER()
        bitmap.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        bitmap.biWidth = 1
        bitmap.biHeight = 1
        bitmap.biPlanes = 1
        bitmap.biBitCount = 24
        let dib = withUnsafeBytes(of: &bitmap) { Data($0) } + Data([20, 40, 240, 0])
        expect(Self.publishNative(UINT(CF_DIB), dib) &&
               NSImage(pasteboard: board)?.size == NSSize(width: 1, height: 1),
               "native DIB-only Windows clipboard decodes as an NSImage")
    }

    private static func publishNative(_ format: UINT, _ bytes: Data) -> Bool {
        guard let owner = CreateWindowExW(0, Array("STATIC".utf16) + [0], nil, 0, 0, 0, 0, 0,
                                         HWND(bitPattern: -3), nil, nil, nil) else { return false }
        defer { DestroyWindow(owner) }
        guard OpenClipboard(owner) else { return false }
        defer { CloseClipboard() }
        guard EmptyClipboard(), let handle = GlobalAlloc(UINT(GMEM_MOVEABLE), SIZE_T(bytes.count)) else { return false }
        guard let data = GlobalLock(handle) else { GlobalFree(handle); return false }
        bytes.copyBytes(to: data.assumingMemoryBound(to: UInt8.self), count: bytes.count)
        GlobalUnlock(handle)
        if SetClipboardData(format, handle) != nil { return true }
        GlobalFree(handle)
        return false
    }

    mutating func nativeReport(at path: URL) throws {
        nativeBoard()
        if passed { results.append("PASS service clipboard finished") }
        try (results.joined(separator: "\n") + "\n").write(to: path, atomically: true, encoding: .utf8)
    }

    mutating func desktopReport(at receipt: URL) throws {
        namedBoard()
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let response = try String(contentsOf: folder.appendingPathComponent("station-handoff.txt"), encoding: .utf8)
        let log = URL(fileURLWithPath: response.trimmingCharacters(in: .whitespacesAndNewlines))
        try Data().write(to: log.appendingPathExtension("ready"))
        print("Checking native formats on the isolated Windows clipboard…")
        let until = Date().addingTimeInterval(35)
        while Date() < until && !FileManager.default.fileExists(atPath: log.appendingPathExtension("done").path) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        let station = try String(contentsOf: log, encoding: .utf8)
        for line in station.split(whereSeparator: \.isNewline) { results.append(String(line)); print(line) }
        expect(station.contains("PASS service clipboard finished"), "service clipboard checks completed")
        if passed { results.append("PASS framework integration finished") }
        try (results.joined(separator: "\n") + "\n").write(to: receipt, atomically: true, encoding: .utf8)
    }
}

do {
    var checks = Checks()
    let receipt = URL(fileURLWithPath: CommandLine.arguments.last!)
    if CommandLine.arguments.contains("--native") { try checks.nativeReport(at: receipt) }
    else { try checks.desktopReport(at: receipt) }
    exit(checks.passed ? 0 : 1)
} catch {
    print(error)
    exit(1)
}
