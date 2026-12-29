import Darwin
import Foundation
import SQLite3

public enum ThreadStoreError: Error, Equatable {
    case invalidProfileId
    case walUnavailable(actualMode: String?)
    case sqlite(code: Int32, message: String)
    case invalidRow
    case unsupportedSchema(Int32)
    case missingThread(String)
    case missingMessage(String)
}

enum Binding {
    case text(String?)
    case date(Date?)

    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        switch self {
        case .text(nil), .date(nil):
            return sqlite3_bind_null(statement, index)
        case .date(let date?):
            return sqlite3_bind_double(statement, index, date.timeIntervalSinceReferenceDate)
        case .text(let text?):
            // SQLite's SQLITE_TRANSIENT macro is not imported into Swift.
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            return sqlite3_bind_text64(statement, index, text, UInt64(text.utf8.count), transient, UInt8(SQLITE_UTF8))
        }
    }
}

struct Row {
    let statement: OpaquePointer

    func text(_ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(statement, column) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    func date(_ column: Int32) -> Date {
        Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, column))
    }

    func real(_ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }
}

/// Owned exclusively by ThreadStore; statements live only for the duration of a query.
final class SQLite {
    private let handle: OpaquePointer

    init(file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Two first opens can both acquire read locks before upgrading to WAL.
        // Serialize only connection setup, before either connection reads the journal mode.
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var connection: OpaquePointer?
        let code = sqlite3_open(file.path, &connection)
        guard code == SQLITE_OK, let connection else {
            let message = String(cString: sqlite3_errmsg(connection))
            Self.close(connection)
            throw ThreadStoreError.sqlite(code: code, message: message)
        }
        handle = connection
        try check(sqlite3_busy_timeout(handle, 5000))
        let mode = try query("PRAGMA journal_mode = WAL") { $0.text(0) }.first ?? nil
        guard mode == "wal" else { throw ThreadStoreError.walUnavailable(actualMode: mode) }
        try execute("PRAGMA foreign_keys = ON")
        try migrate()
    }

    deinit { Self.close(handle) }

    private static func close(_ connection: OpaquePointer?) {
        let result = sqlite3_close_v2(connection)
        assert(result == SQLITE_OK, "SQLite close failed with code \(result)")
    }

    private func check(_ code: Int32) throws {
        guard code == SQLITE_OK else {
            throw ThreadStoreError.sqlite(code: sqlite3_extended_errcode(handle), message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    func execute(_ sql: String) throws {
        try check(sqlite3_exec(handle, sql, nil, nil, nil))
    }

    func change(_ sql: String, _ values: [Binding]) throws -> Bool {
        _ = try query(sql, values) { _ in throw ThreadStoreError.invalidRow }
        return sqlite3_changes(handle) > 0
    }

    func query<T>(_ sql: String, _ values: [Binding] = [], decode: (Row) throws -> T) throws -> [T] {
        var prepared: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &prepared, nil))
        guard let prepared else { throw ThreadStoreError.invalidRow }
        defer { sqlite3_finalize(prepared) }
        for (offset, value) in values.enumerated() {
            try check(value.bind(to: prepared, at: Int32(offset + 1)))
        }
        var rows: [T] = []
        while true {
            let result = sqlite3_step(prepared)
            switch result {
            case SQLITE_ROW: rows.append(try decode(Row(statement: prepared)))
            case SQLITE_DONE: return rows
            default: try check(result)
            }
        }
    }
}
