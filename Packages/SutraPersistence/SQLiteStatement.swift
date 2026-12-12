import Darwin
import Foundation
import SQLite3
import SutraCore

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Exclusive advisory file-lock lease enforcing ADR-012 (one logical database writer).
public final class SQLiteWriterLease {
    private let lockFileDescriptor: Int32

    public init(lockFileURL: URL) throws {
        let directory = lockFileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let dirPath = directory.path(percentEncoded: false)
            _ = chmod(dirPath, S_IRWXU)
        } catch {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Failed to prepare database directory.",
                diagnosticDetail: String(describing: error)
            )
        }

        let path = lockFileURL.path(percentEncoded: false)
        let fd = open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            throw SutraError(
                code: .writerLockUnavailable,
                userMessage: "Unable to open database writer lock.",
                diagnosticDetail: "errno=\(errno)"
            )
        }

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let lockError = errno
            close(fd)
            throw SutraError(
                code: .writerLockUnavailable,
                userMessage: "Another Sutra process currently owns database writes.",
                diagnosticDetail: "flock errno=\(lockError)"
            )
        }

        self.lockFileDescriptor = fd
    }

    deinit {
        flock(lockFileDescriptor, LOCK_UN)
        close(lockFileDescriptor)
    }
}

/// Prepared SQLite statement wrapper with typed parameter binding and column readers.
public final class SQLiteStatement {
    private var handle: OpaquePointer?

    init(db: OpaquePointer, sql: String) throws {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Database query preparation failed.",
                diagnosticDetail: "rc=\(rc) msg=\(msg)"
            )
        }
        self.handle = stmt
    }

    deinit {
        if let handle {
            sqlite3_finalize(handle)
        }
    }

    public func bindNull(at index: Int32) throws {
        guard let handle else { return }
        let rc = sqlite3_bind_null(handle, index)
        try checkBindResult(rc)
    }

    public func reset() {
        guard let handle else { return }
        sqlite3_reset(handle)
        sqlite3_clear_bindings(handle)
    }

    public func bind(_ value: String?, at index: Int32) throws {
        guard let value else {
            try bindNull(at: index)
            return
        }
        guard let handle else { return }
        let rc = value.withCString { cStr in
            sqlite3_bind_text(handle, index, cStr, -1, sqliteTransient)
        }
        try checkBindResult(rc)
    }

    public func bind(_ value: Int64?, at index: Int32) throws {
        guard let value else {
            try bindNull(at: index)
            return
        }
        guard let handle else { return }
        let rc = sqlite3_bind_int64(handle, index, value)
        try checkBindResult(rc)
    }

    public func bind(_ value: Int?, at index: Int32) throws {
        try bind(value.map(Int64.init), at: index)
    }

    public func bind(_ value: Bool, at index: Int32) throws {
        try bind(Int64(value ? 1 : 0), at: index)
    }

    public func bind(_ value: Double?, at index: Int32) throws {
        guard let value else {
            try bindNull(at: index)
            return
        }
        guard let handle else { return }
        let rc = sqlite3_bind_double(handle, index, value)
        try checkBindResult(rc)
    }

    public func bind(_ value: Date?, at index: Int32) throws {
        try bind(value?.timeIntervalSince1970, at: index)
    }

    public func bind(_ value: Data?, at index: Int32) throws {
        guard let value else {
            try bindNull(at: index)
            return
        }
        guard let handle else { return }
        let rc = value.withUnsafeBytes { buffer in
            sqlite3_bind_blob(
                handle,
                index,
                buffer.baseAddress,
                Int32(buffer.count),
                sqliteTransient
            )
        }
        try checkBindResult(rc)
    }

    /// Steps once. Returns `true` when a row is available (`SQLITE_ROW`) and `false` on `SQLITE_DONE`.
    @discardableResult
    public func step() throws -> Bool {
        guard let handle else { return false }
        let rc = sqlite3_step(handle)
        switch rc {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            let db = sqlite3_db_handle(handle)
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Database statement execution failed.",
                diagnosticDetail: "rc=\(rc) msg=\(msg)"
            )
        }
    }

    public func columnIsNull(_ index: Int32) -> Bool {
        guard let handle else { return true }
        return sqlite3_column_type(handle, index) == SQLITE_NULL
    }

    public func columnText(_ index: Int32) -> String? {
        guard let handle, !columnIsNull(index) else { return nil }
        guard let cStr = sqlite3_column_text(handle, index) else { return nil }
        return String(cString: cStr)
    }

    public func columnInt64(_ index: Int32) -> Int64? {
        guard let handle, !columnIsNull(index) else { return nil }
        return sqlite3_column_int64(handle, index)
    }

    public func columnInt(_ index: Int32) -> Int? {
        columnInt64(index).map(Int.init)
    }

    public func columnBool(_ index: Int32) -> Bool {
        (columnInt64(index) ?? 0) != 0
    }

    public func columnDouble(_ index: Int32) -> Double? {
        guard let handle, !columnIsNull(index) else { return nil }
        return sqlite3_column_double(handle, index)
    }

    public func columnDate(_ index: Int32) -> Date? {
        columnDouble(index).map(Date.init(timeIntervalSince1970:))
    }

    public func columnData(_ index: Int32) -> Data? {
        guard let handle, !columnIsNull(index) else { return nil }
        let byteCount = Int(sqlite3_column_bytes(handle, index))
        guard byteCount > 0, let bytes = sqlite3_column_blob(handle, index) else {
            return Data()
        }
        return Data(bytes: bytes, count: byteCount)
    }

    private func checkBindResult(_ rc: Int32) throws {
        guard rc == SQLITE_OK else {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Failed to bind database query parameter.",
                diagnosticDetail: "bind rc=\(rc)"
            )
        }
    }
}
