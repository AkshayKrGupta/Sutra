import Darwin
import Foundation
import SQLite3
import SutraCore

/// Access mode for opening a local `sutra.sqlite` database.
public enum SQLiteOpenMode: Sendable, Equatable {
    case readOnly
    case readWrite
}

/// Low-level connection handle isolated inside `SutraDatabase`.
public final class SQLiteConnection {
    private var db: OpaquePointer?
    public let mode: SQLiteOpenMode

    fileprivate init(url: URL, mode: SQLiteOpenMode) throws {
        self.mode = mode
        let path = url.path(percentEncoded: false)

        if mode == .readOnly, !FileManager.default.fileExists(atPath: path) {
            throw SutraError(
                code: .indexUnavailable,
                userMessage: "Local Sutra database does not exist yet.",
                diagnosticDetail: "Missing sqlite file"
            )
        }

        let flags: Int32 =
            switch mode {
            case .readOnly:
                SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
            case .readWrite:
                SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
            }

        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let handle {
                sqlite3_close(handle)
            }
            throw SutraError(
                code: mode == .readOnly ? .indexUnavailable : .databaseFailure,
                userMessage: "Failed to open local SQLite database.",
                diagnosticDetail: "rc=\(rc) msg=\(msg)"
            )
        }

        self.db = handle
        try applyPragmas()
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    public func prepare(_ sql: String) throws -> SQLiteStatement {
        guard let db else {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Database connection is closed."
            )
        }
        return try SQLiteStatement(db: db, sql: sql)
    }

    public func execute(_ sql: String) throws {
        guard let db else {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Database connection is closed."
            )
        }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let detail = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Database statement execution failed.",
                diagnosticDetail: "rc=\(rc) msg=\(detail)"
            )
        }
    }

    public func inTransaction<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        let beginSQL = mode == .readWrite ? "BEGIN IMMEDIATE;" : "BEGIN DEFERRED;"
        try execute(beginSQL)
        do {
            let result = try body(self)
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    public func scalarInt(_ sql: String) throws -> Int {
        let stmt = try prepare(sql)
        guard try stmt.step(), let value = stmt.columnInt(0) else {
            return 0
        }
        return value
    }

    public func quickIntegrityCheck() throws -> Bool {
        let stmt = try prepare("PRAGMA quick_check;")
        guard try stmt.step() else { return false }
        return stmt.columnText(0)?.lowercased() == "ok"
    }

    /// Ensures database, WAL, SHM, and lock files restrict access strictly to the owner (`0600`).
    public static func enforceOwnerOnlyFilePermissions(forDatabaseURL url: URL) {
        let paths = [
            url.path(percentEncoded: false),
            url.path(percentEncoded: false) + "-wal",
            url.path(percentEncoded: false) + "-shm",
            url.appendingPathExtension("writer.lock").path(percentEncoded: false),
        ]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            _ = chmod(path, S_IRUSR | S_IWUSR)
        }
    }

    /// Returns `true` when the database file exists and has no group/other POSIX permissions (`0600` or stricter).
    public static func hasOwnerOnlyPermissions(forDatabaseURL url: URL) -> Bool {
        let path = url.path(percentEncoded: false)
        guard
            let attrs = try? FileManager.default.attributesOfItem(atPath: path),
            let mode = attrs[.posixPermissions] as? Int
        else {
            return false
        }
        return (mode & 0o077) == 0
    }

    private func applyPragmas() throws {
        switch mode {
        case .readOnly:
            try execute(
                """
                PRAGMA query_only=ON;
                PRAGMA foreign_keys=ON;
                PRAGMA busy_timeout=5000;
                """
            )
        case .readWrite:
            try execute(
                """
                PRAGMA journal_mode=WAL;
                PRAGMA foreign_keys=ON;
                PRAGMA busy_timeout=5000;
                PRAGMA synchronous=NORMAL;
                PRAGMA temp_store=MEMORY;
                """
            )
        }
    }
}

/// Actor-isolated SQLite database coordinator enforcing single-writer lease and WAL safety.
public actor SutraDatabase {
    public let databaseURL: URL
    public let mode: SQLiteOpenMode
    private let writerLease: SQLiteWriterLease?
    private let connection: SQLiteConnection
    private let logger = SutraLogger(category: .persistence)

    public init(
        databaseURL: URL,
        mode: SQLiteOpenMode,
        runMigrations: Bool = true
    ) throws {
        try self.init(
            databaseURL: databaseURL,
            mode: mode,
            runMigrations: runMigrations,
            migrations: SchemaMigrations.all
        )
    }

    internal init(
        databaseURL: URL,
        mode: SQLiteOpenMode,
        runMigrations: Bool,
        migrations: [SQLiteMigration]
    ) throws {
        self.databaseURL = databaseURL
        self.mode = mode

        if mode == .readWrite {
            let lockURL = databaseURL.appendingPathExtension("writer.lock")
            self.writerLease = try SQLiteWriterLease(lockFileURL: lockURL)
        } else {
            self.writerLease = nil
        }

        self.connection = try SQLiteConnection(url: databaseURL, mode: mode)

        if mode == .readWrite, runMigrations {
            try SchemaMigrations.migrateIfNeeded(
                connection: self.connection,
                migrations: migrations,
                logger: logger
            )
        }
        if mode == .readWrite {
            SQLiteConnection.enforceOwnerOnlyFilePermissions(forDatabaseURL: databaseURL)
        }
    }

    public func read<T: Sendable>(_ body: @Sendable (SQLiteConnection) throws -> T) throws -> T {
        try body(connection)
    }

    public func write<T: Sendable>(_ body: @Sendable (SQLiteConnection) throws -> T) throws -> T {
        guard mode == .readWrite else {
            throw SutraError(
                code: .unsupportedOperation,
                userMessage: "Cannot write using a read-only database connection."
            )
        }
        return try connection.inTransaction(body)
    }

    public func currentSchemaVersion() throws -> Int {
        try SchemaMigrations.currentVersion(connection: connection)
    }

    public func verifyIntegrity() throws -> Bool {
        try connection.quickIntegrityCheck()
    }
}
