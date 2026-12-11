import Foundation
import SutraCore

/// Stores cryptographic and perceptual image signatures keyed by file revision token.
public enum FileHashRepository {
    public static func upsert(_ record: FileHashRecord, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            INSERT INTO file_hashes (
                file_id, file_revision_token, size_bytes, sha256_hex, dhash_hex, feature_print_data, computed_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_id) DO UPDATE SET
                file_revision_token = excluded.file_revision_token,
                size_bytes = excluded.size_bytes,
                sha256_hex = excluded.sha256_hex,
                dhash_hex = excluded.dhash_hex,
                feature_print_data = excluded.feature_print_data,
                computed_at = excluded.computed_at;
            """
        )
        try stmt.bind(record.fileID.uuidString, at: 1)
        try stmt.bind(record.fileRevisionToken, at: 2)
        try stmt.bind(record.sizeBytes, at: 3)
        try stmt.bind(record.sha256Hex, at: 4)
        try stmt.bind(record.dHashHex, at: 5)
        try stmt.bind(record.featurePrintData, at: 6)
        try stmt.bind(record.computedAt, at: 7)
        try stmt.step()
    }

    public static func find(
        fileID: UUID,
        matchingRevision revisionToken: String? = nil,
        on conn: SQLiteConnection
    ) throws -> FileHashRecord? {
        let stmt = try conn.prepare(
            """
            SELECT file_id, file_revision_token, size_bytes, sha256_hex, dhash_hex, feature_print_data, computed_at
            FROM file_hashes
            WHERE file_id = ?
            LIMIT 1;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        guard let record = decodeRecord(from: stmt) else { return nil }
        if let revisionToken, record.fileRevisionToken != revisionToken {
            return nil
        }
        return record
    }

    /// Batch-fetches hash records keyed by file UUID, optionally filtering by matching revision token.
    public static func findByFileIDs(
        _ fileIDs: [UUID],
        matchingRevisions: [UUID: String]? = nil,
        on conn: SQLiteConnection
    ) throws -> [UUID: FileHashRecord] {
        var result: [UUID: FileHashRecord] = [:]
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(fileIDs) { chunk, placeholders in
            let stmt = try conn.prepare(
                """
                SELECT file_id, file_revision_token, size_bytes, sha256_hex, dhash_hex, feature_print_data, computed_at
                FROM file_hashes
                WHERE file_id IN (\(placeholders));
                """
            )
            try SQLiteBatchQuery.bindUUIDs(chunk, to: stmt)
            while try stmt.step() {
                guard let record = decodeRecord(from: stmt) else { continue }
                if let expected = matchingRevisions?[record.fileID],
                    record.fileRevisionToken != expected
                {
                    continue
                }
                result[record.fileID] = record
            }
        }
        return result
    }

    public static func delete(fileID: UUID, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare("DELETE FROM file_hashes WHERE file_id = ?;")
        try stmt.bind(fileID.uuidString, at: 1)
        try stmt.step()
    }

    private static func decodeRecord(from stmt: SQLiteStatement) -> FileHashRecord? {
        guard let idString = stmt.columnText(0),
            let fileID = UUID(uuidString: idString),
            let revisionToken = stmt.columnText(1),
            let sizeBytes = stmt.columnInt64(2),
            let sha256Hex = stmt.columnText(3),
            let computedAt = stmt.columnDate(6)
        else {
            return nil
        }
        return FileHashRecord(
            fileID: fileID,
            fileRevisionToken: revisionToken,
            sizeBytes: sizeBytes,
            sha256Hex: sha256Hex,
            dHashHex: stmt.columnText(4),
            featurePrintData: stmt.columnData(5),
            computedAt: computedAt
        )
    }
}

/// Persists optional on-device intelligence classifications, summaries, and tags per revision.
public enum FileInsightRepository {
    public static func upsert(_ insight: FileInsightRecord, on conn: SQLiteConnection) throws {
        let tagsData = try JSONEncoder().encode(insight.suggestedTags)
        let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"

        let stmt = try conn.prepare(
            """
            INSERT INTO file_insights (
                file_id, category, summary, suggested_tags_json, provider_kind, file_revision_token, generated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_id) DO UPDATE SET
                category = excluded.category,
                summary = excluded.summary,
                suggested_tags_json = excluded.suggested_tags_json,
                provider_kind = excluded.provider_kind,
                file_revision_token = excluded.file_revision_token,
                generated_at = excluded.generated_at;
            """
        )
        try stmt.bind(insight.fileID.uuidString, at: 1)
        try stmt.bind(insight.category, at: 2)
        try stmt.bind(insight.summary, at: 3)
        try stmt.bind(tagsJSON, at: 4)
        try stmt.bind(insight.providerKind, at: 5)
        try stmt.bind(insight.fileRevisionToken, at: 6)
        try stmt.bind(insight.generatedAt, at: 7)
        try stmt.step()
    }

    public static func find(
        fileID: UUID,
        matchingRevision revisionToken: String? = nil,
        on conn: SQLiteConnection
    ) throws -> FileInsightRecord? {
        let stmt = try conn.prepare(
            """
            SELECT file_id, category, summary, suggested_tags_json, provider_kind, file_revision_token, generated_at
            FROM file_insights
            WHERE file_id = ?
            LIMIT 1;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        guard let record = decodeRecord(from: stmt) else { return nil }
        if let revisionToken, record.fileRevisionToken != revisionToken {
            return nil
        }
        return record
    }

    /// Batch-fetches cached insights keyed by file UUID, optionally filtering by matching revision token.
    public static func findByFileIDs(
        _ fileIDs: [UUID],
        matchingRevisions: [UUID: String]? = nil,
        on conn: SQLiteConnection
    ) throws -> [UUID: FileInsightRecord] {
        var result: [UUID: FileInsightRecord] = [:]
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(fileIDs) { chunk, placeholders in
            let stmt = try conn.prepare(
                """
                SELECT file_id, category, summary, suggested_tags_json, provider_kind, file_revision_token, generated_at
                FROM file_insights
                WHERE file_id IN (\(placeholders));
                """
            )
            try SQLiteBatchQuery.bindUUIDs(chunk, to: stmt)
            while try stmt.step() {
                guard let record = decodeRecord(from: stmt) else { continue }
                if let expected = matchingRevisions?[record.fileID],
                    record.fileRevisionToken != expected
                {
                    continue
                }
                result[record.fileID] = record
            }
        }
        return result
    }

    private static func decodeRecord(from stmt: SQLiteStatement) -> FileInsightRecord? {
        guard let idString = stmt.columnText(0),
            let fileID = UUID(uuidString: idString),
            let category = stmt.columnText(1),
            let summary = stmt.columnText(2),
            let tagsJSON = stmt.columnText(3),
            let providerKind = stmt.columnText(4),
            let revisionToken = stmt.columnText(5),
            let generatedAt = stmt.columnDate(6)
        else {
            return nil
        }
        let tags =
            (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return FileInsightRecord(
            fileID: fileID,
            category: category,
            summary: summary,
            suggestedTags: tags,
            providerKind: providerKind,
            fileRevisionToken: revisionToken,
            generatedAt: generatedAt
        )
    }
}

/// Manages the durable file operations journal for Trash auditability and restore/undo.
public enum FileOperationJournalRepository {
    public static func insert(_ entry: FileOperationJournalEntry, on conn: SQLiteConnection) throws
    {
        let stmt = try conn.prepare(
            """
            INSERT INTO file_operations_journal (
                id, batch_id, operation_kind, file_id, filename, source_path,
                destination_path, trash_url, expected_revision_token, status,
                error_detail, created_at, completed_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        )
        try stmt.bind(entry.id.uuidString, at: 1)
        try stmt.bind(entry.batchID.uuidString, at: 2)
        try stmt.bind(entry.operationKind.rawValue, at: 3)
        try stmt.bind(entry.fileID?.uuidString, at: 4)
        try stmt.bind(entry.filename, at: 5)
        try stmt.bind(entry.sourcePath, at: 6)
        try stmt.bind(entry.destinationPath, at: 7)
        try stmt.bind(entry.trashURLString, at: 8)
        try stmt.bind(entry.expectedRevisionToken, at: 9)
        try stmt.bind(entry.status.rawValue, at: 10)
        try stmt.bind(entry.errorDetail, at: 11)
        try stmt.bind(entry.createdAt, at: 12)
        try stmt.bind(entry.completedAt, at: 13)
        try stmt.step()
    }

    public static func updateStatus(
        id: UUID,
        status: FileOperationStatus,
        errorDetail: String? = nil,
        completedAt: Date? = Date(),
        on conn: SQLiteConnection
    ) throws {
        let stmt = try conn.prepare(
            """
            UPDATE file_operations_journal
            SET status = ?, error_detail = ?, completed_at = COALESCE(?, completed_at)
            WHERE id = ?;
            """
        )
        try stmt.bind(status.rawValue, at: 1)
        try stmt.bind(errorDetail, at: 2)
        try stmt.bind(completedAt, at: 3)
        try stmt.bind(id.uuidString, at: 4)
        try stmt.step()
    }

    public static func find(
        id: UUID, on conn: SQLiteConnection
    ) throws -> FileOperationJournalEntry? {
        let stmt = try conn.prepare(
            """
            SELECT id, batch_id, operation_kind, file_id, filename, source_path,
                   destination_path, trash_url, expected_revision_token, status,
                   error_detail, created_at, completed_at
            FROM file_operations_journal
            WHERE id = ?
            LIMIT 1;
            """
        )
        try stmt.bind(id.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        return decodeEntry(from: stmt)
    }

    public static func listRecent(
        limit: Int = 50,
        on conn: SQLiteConnection
    ) throws -> [FileOperationJournalEntry] {
        let stmt = try conn.prepare(
            """
            SELECT id, batch_id, operation_kind, file_id, filename, source_path,
                   destination_path, trash_url, expected_revision_token, status,
                   error_detail, created_at, completed_at
            FROM file_operations_journal
            ORDER BY created_at DESC
            LIMIT ?;
            """
        )
        try stmt.bind(max(1, limit), at: 1)
        var entries: [FileOperationJournalEntry] = []
        while try stmt.step() {
            if let entry = decodeEntry(from: stmt) {
                entries.append(entry)
            }
        }
        return entries
    }

    private static func decodeEntry(from stmt: SQLiteStatement) -> FileOperationJournalEntry? {
        guard let idString = stmt.columnText(0),
            let id = UUID(uuidString: idString),
            let batchString = stmt.columnText(1),
            let batchID = UUID(uuidString: batchString),
            let kindRaw = stmt.columnText(2),
            let operationKind = FileOperationKind(rawValue: kindRaw),
            let filename = stmt.columnText(4),
            let sourcePath = stmt.columnText(5),
            let expectedRevision = stmt.columnText(8),
            let statusRaw = stmt.columnText(9),
            let status = FileOperationStatus(rawValue: statusRaw),
            let createdAt = stmt.columnDate(11)
        else {
            return nil
        }

        let fileID = stmt.columnText(3).flatMap(UUID.init(uuidString:))
        return FileOperationJournalEntry(
            id: id,
            batchID: batchID,
            operationKind: operationKind,
            fileID: fileID,
            filename: filename,
            sourcePath: sourcePath,
            destinationPath: stmt.columnText(6),
            trashURLString: stmt.columnText(7),
            expectedRevisionToken: expectedRevision,
            status: status,
            errorDetail: stmt.columnText(10),
            createdAt: createdAt,
            completedAt: stmt.columnDate(12)
        )
    }
}
