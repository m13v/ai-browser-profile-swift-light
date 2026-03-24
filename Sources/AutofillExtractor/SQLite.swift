import Foundation
import SQLite3

/// Minimal SQLite wrapper for read-only access.
final class SQLiteDatabase {
    private var db: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(db)
            throw AutofillError.sqliteError(msg)
        }
    }

    deinit {
        sqlite3_close(db)
    }

    /// Execute a query and return rows as [[column: value]] dictionaries.
    func query(_ sql: String) throws -> [[String: String]] {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            throw AutofillError.sqliteError(msg)
        }
        defer { sqlite3_finalize(stmt) }

        let colCount = sqlite3_column_count(stmt)
        var colNames: [String] = []
        for i in 0..<colCount {
            colNames.append(String(cString: sqlite3_column_name(stmt, i)))
        }

        var rows: [[String: String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: String] = [:]
            for i in 0..<colCount {
                if let text = sqlite3_column_text(stmt, i) {
                    row[colNames[Int(i)]] = String(cString: text)
                }
            }
            rows.append(row)
        }
        return rows
    }

    /// Execute a query and return rows as [[column: value]] with Int support.
    func queryWithInts(_ sql: String) throws -> [[String: Any]] {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            throw AutofillError.sqliteError(msg)
        }
        defer { sqlite3_finalize(stmt) }

        let colCount = sqlite3_column_count(stmt)
        var colNames: [String] = []
        for i in 0..<colCount {
            colNames.append(String(cString: sqlite3_column_name(stmt, i)))
        }

        var rows: [[String: Any]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for i in 0..<colCount {
                let colType = sqlite3_column_type(stmt, i)
                switch colType {
                case SQLITE_INTEGER:
                    row[colNames[Int(i)]] = Int(sqlite3_column_int64(stmt, i))
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(stmt, i) {
                        row[colNames[Int(i)]] = String(cString: text)
                    }
                default:
                    break
                }
            }
            rows.append(row)
        }
        return rows
    }
}

enum AutofillError: Error, LocalizedError {
    case sqliteError(String)
    case fileNotFound(String)

    var errorDescription: String? {
        switch self {
        case .sqliteError(let msg): return "SQLite error: \(msg)"
        case .fileNotFound(let path): return "File not found: \(path)"
        }
    }
}
