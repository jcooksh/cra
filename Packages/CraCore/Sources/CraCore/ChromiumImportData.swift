import Foundation

public enum ChromiumImportData {
    public static func bookmarks(_ data: Data, file: String = "", skip: (ImportSkip) -> Void = { _ in })
        -> (bar: [ImportOutlineItem], other: [ImportOutlineItem]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = root["roots"] as? [String: Any] else {
            skip(.unreadable("Bookmarks", file: file))
            return ([], [])
        }
        func convert(_ node: [String: Any]) -> ImportOutlineItem? {
            let name = node["name"] as? String ?? ""
            let created = (node["date_added"] as? String).flatMap(Int64.init).map(chromiumDate) ?? Date()
            if node["type"] as? String == "url", let u = node["url"] as? String, ImportedAddress.keeps(u) {
                return ImportOutlineItem(title: name, url: u, createdAt: created)
            }
            if node["type"] as? String == "url" { ImportSkip.leftOut(node["url"] as? String, title: name).map(skip) }
            if node["type"] as? String == "folder" {
                let kids = (node["children"] as? [[String: Any]] ?? []).compactMap(convert)
                return kids.isEmpty ? nil : ImportOutlineItem(title: name, children: kids, createdAt: created)
            }
            return nil
        }
        func children(_ key: String) -> [ImportOutlineItem] {
            ((roots[key] as? [String: Any])?["children"] as? [[String: Any]] ?? []).compactMap(convert)
        }
        return (children("bookmark_bar"), children("other") + children("synced"))
    }

    /// Chromium microseconds since 1601-01-01.
    public static func chromiumDate(_ micros: Int64) -> Date {
        Date(timeIntervalSince1970: Double(micros) / 1_000_000 - 11_644_473_600)
    }

    /// `file` names the session in the row an unreadable one adds.
    public static func parseSession(_ data: Data, file: String = "", skip: (ImportSkip) -> Void = { _ in }) -> [ImportOutlineItem] {
        let b = [UInt8](data)
        guard b.count > 8, b[0] == 0x53, b[1] == 0x4E, b[2] == 0x53, b[3] == 0x53 else { skip(.unreadable("Open tabs", file: file)); return [] }
        let version = le32(b, 4)
        guard version == 1 || version == 3 else { skip(.unreadable("Open tabs", file: file)); return [] }   // 2 and 4 are encrypted
        struct Tab { var window: Int32 = 0; var index: Int32 = 0; var selected: Int32 = -1; var navs: [Int32: (String, String)] = [:] }
        var tabs: [Int32: Tab] = [:], closedTabs = Set<Int32>(), closedWindows = Set<Int32>()
        var p = 8
        while p + 3 <= b.count {
            let size = Int(UInt16(b[p]) | UInt16(b[p + 1]) << 8)
            guard size >= 1, p + 2 + size <= b.count else { break }
            let id = b[p + 2]
            let body = Array(b[(p + 3)..<(p + 2 + size)])
            p += 2 + size
            switch id {
            case 0 where body.count >= 8:   // SetTabWindow {window, tab}
                tabs[le32s(body, 4), default: Tab()].window = le32s(body, 0)
            case 2 where body.count >= 8:   // SetTabIndexInWindow {tab, index}
                tabs[le32s(body, 0), default: Tab()].index = le32s(body, 4)
            case 6:                         // UpdateTabNavigation (pickle)
                var r = PickleReader(body)
                guard let tab = r.int32(), let idx = r.int32(), let url = r.string() else { continue }
                let title = r.string16() ?? ""
                tabs[tab, default: Tab()].navs[idx] = (url, title)
            case 7 where body.count >= 8:   // SetSelectedNavigationIndex {tab, index}
                tabs[le32s(body, 0), default: Tab()].selected = le32s(body, 4)
            case 16 where body.count >= 4:  // TabClosed
                closedTabs.insert(le32s(body, 0))
            case 17 where body.count >= 4:  // WindowClosed
                closedWindows.insert(le32s(body, 0))
            default: break
            }
        }
        return tabs.filter { !closedTabs.contains($0.key) && !closedWindows.contains($0.value.window) }
            .sorted { ($0.value.window, $0.value.index) < ($1.value.window, $1.value.index) }
            .compactMap { _, t -> ImportOutlineItem? in
                let nav = t.navs[t.selected] ?? t.navs.max(by: { $0.key < $1.key })?.value
                guard let nav, ImportedAddress.keeps(nav.0) else { ImportSkip.leftOut(nav?.0, title: nav?.1 ?? "").map(skip); return nil }
                return ImportOutlineItem(title: nav.1, url: nav.0)
            }
    }

    private static func le32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
    private static func le32s(_ b: [UInt8], _ i: Int) -> Int32 { Int32(bitPattern: le32(b, i)) }

    /// base::Pickle: uint32 payload size, then 4-byte aligned fields.
    private struct PickleReader {
        let b: [UInt8]
        var p = 4
        init(_ b: [UInt8]) { self.b = b }
        mutating func int32() -> Int32? {
            guard p + 4 <= b.count else { return nil }
            defer { p += 4 }
            return ChromiumImportData.le32s(b, p)
        }
        mutating func string() -> String? {
            guard let n = int32(), n >= 0, p + Int(n) <= b.count else { return nil }
            defer { p += (Int(n) + 3) & ~3 }
            return String(decoding: b[p..<(p + Int(n))], as: UTF8.self)
        }
        mutating func string16() -> String? {
            guard let n = int32(), n >= 0, p + Int(n) * 2 <= b.count else { return nil }
            let units = stride(from: p, to: p + Int(n) * 2, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }
            p += (Int(n) * 2 + 3) & ~3
            return String(decoding: units, as: UTF16.self)
        }
    }
}
