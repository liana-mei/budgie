import Foundation
import SQLite3

/// A small wrapper around the SQLite built into macOS. Values are always bound, never put into the SQL.
final class Database {
    enum Value: Equatable {
        case text(String)
        case integer(Int)
        case null

        var text: String? { if case .text(let value) = self { value } else { nil } }
        var integer: Int? { if case .integer(let value) = self { value } else { nil } }
    }

    private let handle: OpaquePointer

    /// Opens a database file. Only this process can use it until it is closed.
    init(file: URL, create: Bool) throws(StorageError) {
        handle = try Self.open(file.path, SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0))
        // The folder is private already. This is a second layer, and SQLite's journal copies it.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try execute("PRAGMA locking_mode = EXCLUSIVE")
        try execute("PRAGMA trusted_schema = OFF")
        // Wait for the disk at each save, so a power cut can't lose or tear one.
        try execute("PRAGMA synchronous = EXTRA")
        try execute("PRAGMA fullfsync = ON")
        try execute("BEGIN EXCLUSIVE")
        try execute("COMMIT")
    }

    /// Opens a copy in memory, so reading a backup never changes it or writes it out unencrypted.
    init(contents: Data) throws(StorageError) {
        handle = try Self.open(":memory:", SQLITE_OPEN_READWRITE)
        try execute("PRAGMA trusted_schema = OFF")
        guard !contents.isEmpty, let buffer = sqlite3_malloc64(UInt64(contents.count)) else { throw .damaged }
        contents.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let size = Int64(contents.count)
        // SQLite frees the buffer, even if this fails.
        try check(sqlite3_deserialize(handle, "main", buffer.assumingMemoryBound(to: UInt8.self), size, size,
                                      UInt32(SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_RESIZEABLE)))
    }

    deinit { sqlite3_close_v2(handle) }

    private static func open(_ path: String, _ flags: Int32) throws(StorageError) -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            throw .cannotOpen
        }
        return handle
    }

    func execute(_ sql: String) throws(StorageError) {
        try check(sqlite3_exec(handle, sql, nil, nil, nil))
    }

    @discardableResult
    func rows(_ sql: String, _ values: [Value] = []) throws(StorageError) -> [[Value]] {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in zip(Int32(1)..., values) {
            switch value {
            case .text(let text): try check(sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), copied))
            case .integer(let number): try check(sqlite3_bind_int64(statement, index, Int64(number)))
            case .null: try check(sqlite3_bind_null(statement, index))
            }
        }
        var found: [[Value]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return found }
            guard code == SQLITE_ROW else { throw Self.problem(code) }
            found.append((0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: .integer(Int(sqlite3_column_int64(statement, column)))
                case SQLITE_NULL: .null
                default: .text(Self.text(statement, column))
                }
            })
        }
    }

    /// Uses the length, not the first zero byte, so unusual text comes back whole.
    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        guard let start = sqlite3_column_text(statement, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
    }

    /// Saves everything the work does, or nothing.
    func atomically(_ work: () throws(StorageError) -> Void) throws(StorageError) {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Writes unfinished changes to disk early. Only the crash test needs this.
    func flushToDisk() { sqlite3_db_cacheflush(handle) }

    /// The whole database as the bytes of a database file.
    func contents() throws(StorageError) -> Data {
        var size: Int64 = 0
        guard let bytes = sqlite3_serialize(handle, "main", &size, 0) else { throw .cannotBackUp }
        defer { sqlite3_free(bytes) }
        return Data(bytes: bytes, count: Int(size))
    }

    private func check(_ code: Int32) throws(StorageError) {
        guard code == SQLITE_OK else { throw Self.problem(code) }
    }

    /// SQLite's own message is dropped, because it can quote data.
    private static func problem(_ code: Int32) -> StorageError {
        switch code & 0xFF {
        case SQLITE_BUSY, SQLITE_LOCKED: .inUse
        case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_ERROR, SQLITE_MISMATCH: .damaged
        case SQLITE_CANTOPEN: .cannotOpen
        default: .cannotSave
        }
    }
}
