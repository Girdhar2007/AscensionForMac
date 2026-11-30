import Foundation
import SQLite3

public enum SQLValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
}

public struct DatabaseError: Error, CustomStringConvertible {
    public let description: String
}

public struct Row {
    fileprivate var values: [String: SQLValue]

    public subscript(_ column: String) -> SQLValue { values[column] ?? .null }

    public func string(_ c: String) -> String? {
        if case .text(let s) = self[c] { return s }
        return nil
    }
    public func double(_ c: String) -> Double? {
        switch self[c] {
        case .double(let d): d
        case .int(let i): Double(i)
        default: nil
        }
    }
    public func int(_ c: String) -> Int? {
        switch self[c] {
        case .int(let i): Int(i)
        case .double(let d): Int(d)
        default: nil
        }
    }
    public func bool(_ c: String) -> Bool? { int(c).map { $0 != 0 } }
    public func date(_ c: String) -> Date? { double(c).map(Date.init(timeIntervalSince1970:)) }
    public func uuid(_ c: String) -> UUID? { string(c).flatMap(UUID.init(uuidString:)) }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A minimal SQLite wrapper. WAL mode keeps writes crash-safe.
public final class Database {
    private var handle: OpaquePointer?

    /// Pass ":memory:" for an in-memory database.
    public init(path: String, readOnly: Bool = false) throws {
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close_v2(handle)
            throw DatabaseError(description: "open \(path): \(message)")
        }
        if readOnly {
            sqlite3_busy_timeout(handle, 2000)
        } else {
            try execute("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL;")
        }
    }

    deinit { sqlite3_close_v2(handle) }

    private var lastError: String { String(cString: sqlite3_errmsg(handle)) }

    /// Runs one or more statements with no parameters.
    public func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw DatabaseError(description: "\(lastError) in: \(sql)")
        }
    }

    public func run(_ sql: String, _ params: [SQLValue] = []) throws {
        _ = try query(sql, params)
    }

    public func query(_ sql: String, _ params: [SQLValue] = []) throws -> [Row] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DatabaseError(description: "\(lastError) in: \(sql)")
        }
        defer { sqlite3_finalize(stmt) }

        for (i, value) in params.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case .null: sqlite3_bind_null(stmt, index)
            case .int(let v): sqlite3_bind_int64(stmt, index, v)
            case .double(let v): sqlite3_bind_double(stmt, index, v)
            case .text(let v): sqlite3_bind_text(stmt, index, v, -1, SQLITE_TRANSIENT)
            }
        }

        var rows: [Row] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw DatabaseError(description: "\(lastError) in: \(sql)") }
            var values: [String: SQLValue] = [:]
            for c in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, c))
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: values[name] = .int(sqlite3_column_int64(stmt, c))
                case SQLITE_FLOAT: values[name] = .double(sqlite3_column_double(stmt, c))
                case SQLITE_TEXT: values[name] = .text(String(cString: sqlite3_column_text(stmt, c)))
                default: values[name] = .null
                }
            }
            rows.append(Row(values: values))
        }
        return rows
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public var userVersion: Int {
        get { (try? query("PRAGMA user_version").first?.int("user_version")) ?? 0 }
        set { try? execute("PRAGMA user_version = \(newValue)") }
    }

    /// Writes a consistent copy of the database to `path`.
    public func backup(to path: String) throws {
        try? FileManager.default.removeItem(atPath: path)
        try run("VACUUM INTO ?", [.text(path)])
    }
}

// MARK: - Binding helpers

extension SQLValue {
    public init(_ v: String?) { self = v.map { .text($0) } ?? .null }
    public init(_ v: UUID?) { self = v.map { .text($0.uuidString) } ?? .null }
    public init(_ v: Date?) { self = v.map { .double($0.timeIntervalSince1970) } ?? .null }
    public init(_ v: Double?) { self = v.map { .double($0) } ?? .null }
    public init(_ v: Int?) { self = v.map { .int(Int64($0)) } ?? .null }
    public init(_ v: Bool?) { self = v.map { .int($0 ? 1 : 0) } ?? .null }
}
