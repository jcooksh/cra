import Foundation
import SQLite3

/// A read-only snapshot of a database another app may hold open: the file and
/// its -wal/-shm are copied to a temporary folder first, so the read never
/// touches (or waits on) the original.
final class SQLiteSnapshot {
    private var db: OpaquePointer?
    private let dir: URL

    init?(copying url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        dir = fm.temporaryDirectory.appendingPathComponent("cra-import-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm", "-journal"] where fm.fileExists(atPath: url.path + suffix) {
                try fm.copyItem(atPath: url.path + suffix, toPath: dir.appendingPathComponent(url.lastPathComponent + suffix).path)
            }
        } catch {
            try? fm.removeItem(at: dir)
            return nil
        }
        guard sqlite3_open_v2(dir.appendingPathComponent(url.lastPathComponent).path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            try? fm.removeItem(at: dir)
            return nil
        }
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: dir)
    }

    func columns(of table: String) -> Set<String> {
        Set(rows("SELECT name FROM pragma_table_info('\(table)')").compactMap { $0["name"] as? String })
    }

    func scalar(_ sql: String) -> Any? { rows(sql).first?.values.first }

    /// Rows as [column: Int64 | Double | String | Data].
    func rows(_ sql: String) -> [[String: Any]] { SQLite.rows(db, sql) }
}

enum SQLite {
    static func rows(_ db: OpaquePointer?, _ sql: String) -> [[String: Any]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [[String: Any]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = sqlite3_column_int64(stmt, i)
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(stmt, i)
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(stmt, i))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(stmt, i))
                    row[name] = n > 0 ? Data(bytes: sqlite3_column_blob(stmt, i), count: n) : Data()
                default: break
                }
            }
            out.append(row)
        }
        return out
    }

    /// Binds Int64, Int, Bool, Double, String and Data; anything else is NULL.
    static func bind(_ stmt: OpaquePointer?, _ values: [Any?]) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case let x as Int64: sqlite3_bind_int64(stmt, idx, x)
            case let x as Int: sqlite3_bind_int64(stmt, idx, Int64(x))
            case let x as Bool: sqlite3_bind_int64(stmt, idx, x ? 1 : 0)
            case let x as Double: sqlite3_bind_double(stmt, idx, x)
            case let x as String: sqlite3_bind_text(stmt, idx, x, -1, transient)
            case let x as Data: _ = x.withUnsafeBytes { sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(x.count), transient) }
            default: sqlite3_bind_null(stmt, idx)
            }
        }
    }
}
