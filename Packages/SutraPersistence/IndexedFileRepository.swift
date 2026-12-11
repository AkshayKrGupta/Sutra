import Foundation
import SutraCore

/// Persistence operations for `files` and `file_metadata`.
public enum IndexedFileRepository {
    private static let fileSelectColumnsSQL = """
        id, root_id, volume_id, resource_id, path, filename, file_extension,
        uti, size_bytes, created_at, modified_at, revision_token, status,
        last_seen_session_id, indexed_at, updated_at
        """

    static let summarySelectColumnsSQL = """
        f.id, f.root_id, f.volume_id, f.resource_id, f.path, f.filename,
        f.file_extension, f.uti, f.size_bytes, f.created_at, f.modified_at,
        f.revision_token, f.status, f.last_seen_session_id, f.indexed_at,
        f.updated_at, m.localized_kind, m.is_directory, m.is_package,
        m.is_hidden, m.is_symbolic_link, m.content_type_description
        """

    public static func upsert(
        _ file: IndexedFile,
        metadata: FileMetadataRecord?,
        on conn: SQLiteConnection
    ) throws {
        let fileStmt = try conn.prepare(
            """
            INSERT INTO files (
                id, root_id, volume_id, resource_id, path, filename, file_extension,
                uti, size_bytes, created_at, modified_at, revision_token, status,
                last_seen_session_id, indexed_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                root_id = excluded.root_id,
                volume_id = excluded.volume_id,
                resource_id = excluded.resource_id,
                path = excluded.path,
                filename = excluded.filename,
                file_extension = excluded.file_extension,
                uti = excluded.uti,
                size_bytes = excluded.size_bytes,
                created_at = excluded.created_at,
                modified_at = excluded.modified_at,
                revision_token = excluded.revision_token,
                status = excluded.status,
                last_seen_session_id = excluded.last_seen_session_id,
                updated_at = excluded.updated_at;
            """
        )
        try fileStmt.bind(file.id.uuidString, at: 1)
        try fileStmt.bind(file.rootID.uuidString, at: 2)
        try fileStmt.bind(file.identity.volumeIdentifier, at: 3)
        try fileStmt.bind(file.identity.resourceIdentifier, at: 4)
        try fileStmt.bind(file.path, at: 5)
        try fileStmt.bind(file.filename, at: 6)
        try fileStmt.bind(file.fileExtension, at: 7)
        try fileStmt.bind(file.uti, at: 8)
        try fileStmt.bind(file.sizeBytes, at: 9)
        try fileStmt.bind(file.createdAt, at: 10)
        try fileStmt.bind(file.modifiedAt, at: 11)
        try fileStmt.bind(file.identity.revisionToken, at: 12)
        try fileStmt.bind(file.status.rawValue, at: 13)
        try fileStmt.bind(file.lastSeenSessionID?.uuidString, at: 14)
        try fileStmt.bind(file.indexedAt, at: 15)
        try fileStmt.bind(file.updatedAt, at: 16)
        try fileStmt.step()

        if let metadata {
            let metaStmt = try conn.prepare(
                """
                INSERT INTO file_metadata (
                    file_id, localized_kind, is_directory, is_package,
                    is_hidden, is_symbolic_link, content_type_description
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(file_id) DO UPDATE SET
                    localized_kind = excluded.localized_kind,
                    is_directory = excluded.is_directory,
                    is_package = excluded.is_package,
                    is_hidden = excluded.is_hidden,
                    is_symbolic_link = excluded.is_symbolic_link,
                    content_type_description = excluded.content_type_description;
                """
            )
            try metaStmt.bind(metadata.fileID.uuidString, at: 1)
            try metaStmt.bind(metadata.localizedKind, at: 2)
            try metaStmt.bind(metadata.isDirectory, at: 3)
            try metaStmt.bind(metadata.isPackage, at: 4)
            try metaStmt.bind(metadata.isHidden, at: 5)
            try metaStmt.bind(metadata.isSymbolicLink, at: 6)
            try metaStmt.bind(metadata.contentTypeDescription, at: 7)
            try metaStmt.step()
        }
    }

    public static func markSeen(
        fileID: UUID,
        sessionID: UUID,
        updatedAt: Date,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE files
            SET status = ?, last_seen_session_id = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(FileStatus.active.rawValue, at: 1)
        try stmt.bind(sessionID.uuidString, at: 2)
        try stmt.bind(updatedAt, at: 3)
        try stmt.bind(fileID.uuidString, at: 4)
        try stmt.step()
    }

    public static func updateStatus(
        fileID: UUID,
        status: FileStatus,
        updatedAt: Date,
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE files
            SET status = ?, updated_at = ?
            WHERE id = ?;
            """
        )
        try stmt.bind(status.rawValue, at: 1)
        try stmt.bind(updatedAt, at: 2)
        try stmt.bind(fileID.uuidString, at: 3)
        try stmt.step()
    }

    public static func listFiles(
        forRootID rootID: UUID,
        on conn: SQLiteConnection
    ) throws -> [IndexedFile] {
        let stmt = try conn.prepare(
            """
            SELECT \(fileSelectColumnsSQL)
            FROM files
            WHERE root_id = ?
            ORDER BY path ASC;
            """
        )
        try stmt.bind(rootID.uuidString, at: 1)
        var results: [IndexedFile] = []
        while try stmt.step() {
            if let file = decodeFile(from: stmt) {
                results.append(file)
            }
        }
        return results
    }

    public static func listSummaries(
        rootID: UUID? = nil,
        status: FileStatus? = nil,
        limit: Int = 200,
        offset: Int = 0,
        on conn: SQLiteConnection
    ) throws -> [IndexedFileSummary] {
        var clauses: [String] = []
        if rootID != nil {
            clauses.append("f.root_id = ?")
        }
        if status != nil {
            clauses.append("f.status = ?")
        }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")

        let sql = """
            SELECT \(summarySelectColumnsSQL)
            FROM files f
            LEFT JOIN file_metadata m ON m.file_id = f.id
            \(whereClause)
            ORDER BY f.path ASC
            LIMIT ? OFFSET ?;
            """
        let stmt = try conn.prepare(sql)
        var index: Int32 = 1
        if let rootID {
            try stmt.bind(rootID.uuidString, at: index)
            index += 1
        }
        if let status {
            try stmt.bind(status.rawValue, at: index)
            index += 1
        }
        try stmt.bind(max(1, limit), at: index)
        try stmt.bind(max(0, offset), at: index + 1)

        var summaries: [IndexedFileSummary] = []
        while try stmt.step() {
            if let summary = decodeSummary(from: stmt) {
                summaries.append(summary)
            }
        }
        return summaries
    }

    /// Fetches a single `IndexedFileSummary` by file UUID without loading sibling rows.
    public static func findSummary(
        byID fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> IndexedFileSummary? {
        let sql = """
            SELECT \(summarySelectColumnsSQL)
            FROM files f
            LEFT JOIN file_metadata m ON m.file_id = f.id
            WHERE f.id = ?
            LIMIT 1;
            """
        let stmt = try conn.prepare(sql)
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeSummary(from: stmt)
    }

    /// Batch-fetches `IndexedFile` rows keyed by UUID using chunked `IN (...)` queries.
    public static func findByFileIDs(
        _ fileIDs: [UUID],
        on conn: SQLiteConnection
    ) throws -> [UUID: IndexedFile] {
        var result: [UUID: IndexedFile] = [:]
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(fileIDs) { chunk, placeholders in
            let stmt = try conn.prepare(
                """
                SELECT \(fileSelectColumnsSQL)
                FROM files
                WHERE id IN (\(placeholders));
                """
            )
            try SQLiteBatchQuery.bindUUIDs(chunk, to: stmt)
            while try stmt.step() {
                if let file = decodeFile(from: stmt) {
                    result[file.id] = file
                }
            }
        }
        return result
    }

    static func decodeSummary(from stmt: SQLiteStatement) -> IndexedFileSummary? {
        guard let file = decodeFile(from: stmt) else { return nil }
        let metadata: FileMetadataRecord? =
            if stmt.columnIsNull(16) && stmt.columnIsNull(17) && stmt.columnIsNull(21) {
                nil
            } else {
                FileMetadataRecord(
                    fileID: file.id,
                    localizedKind: stmt.columnText(16),
                    isDirectory: stmt.columnBool(17),
                    isPackage: stmt.columnBool(18),
                    isHidden: stmt.columnBool(19),
                    isSymbolicLink: stmt.columnBool(20),
                    contentTypeDescription: stmt.columnText(21)
                )
            }
        return IndexedFileSummary(file: file, metadata: metadata)
    }

    public static func find(
        byID id: UUID,
        on conn: SQLiteConnection
    ) throws -> IndexedFile? {
        let stmt = try conn.prepare(
            """
            SELECT \(fileSelectColumnsSQL)
            FROM files
            WHERE id = ?;
            """
        )
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeFile(from: stmt)
    }

    public static func find(
        byPath path: String,
        on conn: SQLiteConnection
    ) throws -> IndexedFile? {
        let stmt = try conn.prepare(
            """
            SELECT \(fileSelectColumnsSQL)
            FROM files
            WHERE path = ?
            ORDER BY updated_at DESC
            LIMIT 1;
            """
        )
        try stmt.bind(path, at: 1)
        guard try stmt.step() else { return nil }
        return decodeFile(from: stmt)
    }

    public static func count(
        rootID: UUID? = nil,
        status: FileStatus? = .active,
        on conn: SQLiteConnection
    ) throws -> Int {
        var clauses: [String] = []
        if rootID != nil { clauses.append("root_id = ?") }
        if status != nil { clauses.append("status = ?") }
        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let stmt = try conn.prepare("SELECT COUNT(*) FROM files \(whereClause);")
        var index: Int32 = 1
        if let rootID {
            try stmt.bind(rootID.uuidString, at: index)
            index += 1
        }
        if let status {
            try stmt.bind(status.rawValue, at: index)
        }
        guard try stmt.step(), let value = stmt.columnInt(0) else { return 0 }
        return value
    }

    public static func removeFiles(ids: [UUID], on conn: SQLiteConnection) throws {
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(ids) { chunk, placeholders in
            let stmt = try conn.prepare("DELETE FROM files WHERE id IN (\(placeholders));")
            try SQLiteBatchQuery.bindUUIDs(chunk, to: stmt)
            try stmt.step()
        }
    }

    private static func decodeFile(from stmt: SQLiteStatement) -> IndexedFile? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let rootIDText = stmt.columnText(1),
            let rootID = UUID(uuidString: rootIDText),
            let path = stmt.columnText(4),
            let filename = stmt.columnText(5),
            let fileExtension = stmt.columnText(6),
            let uti = stmt.columnText(7),
            let sizeBytes = stmt.columnInt64(8),
            let revisionToken = stmt.columnText(11),
            let statusRaw = stmt.columnText(12),
            let status = FileStatus(rawValue: statusRaw),
            let indexedAt = stmt.columnDate(14),
            let updatedAt = stmt.columnDate(15)
        else {
            return nil
        }

        let sessionID = stmt.columnText(13).flatMap(UUID.init(uuidString:))
        let identity = FileIdentity(
            volumeIdentifier: stmt.columnText(2),
            resourceIdentifier: stmt.columnText(3),
            revisionToken: revisionToken
        )

        return IndexedFile(
            id: id,
            rootID: rootID,
            identity: identity,
            path: path,
            filename: filename,
            fileExtension: fileExtension,
            uti: uti,
            sizeBytes: sizeBytes,
            createdAt: stmt.columnDate(9),
            modifiedAt: stmt.columnDate(10),
            status: status,
            lastSeenSessionID: sessionID,
            indexedAt: indexedAt,
            updatedAt: updatedAt
        )
    }
}
