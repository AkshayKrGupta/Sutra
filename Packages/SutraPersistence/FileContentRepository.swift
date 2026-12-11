import Foundation
import SutraCore

/// Persistence operations for `file_content` and `file_pages`.
public enum FileContentRepository {
    public static func upsert(
        _ content: FileContentRecord,
        pages: [FilePageRecord],
        on conn: SQLiteConnection
    ) throws {
        let warningsJSON: String?
        if content.warnings.isEmpty {
            warningsJSON = nil
        } else if let data = try? JSONEncoder().encode(content.warnings) {
            warningsJSON = String(decoding: data, as: UTF8.self)
        } else {
            warningsJSON = nil
        }

        let contentStmt = try conn.prepare(
            """
            INSERT INTO file_content (
                file_id, extractor_id, extractor_version, status, full_text,
                page_count, character_count, warnings_json, file_revision_token, extracted_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(file_id) DO UPDATE SET
                extractor_id = excluded.extractor_id,
                extractor_version = excluded.extractor_version,
                status = excluded.status,
                full_text = excluded.full_text,
                page_count = excluded.page_count,
                character_count = excluded.character_count,
                warnings_json = excluded.warnings_json,
                file_revision_token = excluded.file_revision_token,
                extracted_at = excluded.extracted_at;
            """
        )
        try contentStmt.bind(content.fileID.uuidString, at: 1)
        try contentStmt.bind(content.extractorID, at: 2)
        try contentStmt.bind(content.extractorVersion, at: 3)
        try contentStmt.bind(content.status.rawValue, at: 4)
        try contentStmt.bind(content.fullText, at: 5)
        try contentStmt.bind(content.pageCount, at: 6)
        try contentStmt.bind(content.characterCount, at: 7)
        try contentStmt.bind(warningsJSON, at: 8)
        try contentStmt.bind(content.fileRevisionToken, at: 9)
        try contentStmt.bind(content.extractedAt, at: 10)
        try contentStmt.step()

        let deletePagesStmt = try conn.prepare("DELETE FROM file_pages WHERE file_id = ?;")
        try deletePagesStmt.bind(content.fileID.uuidString, at: 1)
        try deletePagesStmt.step()

        for page in pages {
            let pageStmt = try conn.prepare(
                """
                INSERT INTO file_pages (
                    id, file_id, page_number, label, source_kind, text,
                    recognition_level, detected_language
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """
            )
            try pageStmt.bind(page.id.uuidString, at: 1)
            try pageStmt.bind(page.fileID.uuidString, at: 2)
            try pageStmt.bind(page.pageNumber, at: 3)
            try pageStmt.bind(page.label, at: 4)
            try pageStmt.bind(page.sourceKind.rawValue, at: 5)
            try pageStmt.bind(page.text, at: 6)
            try pageStmt.bind(page.recognitionLevel, at: 7)
            try pageStmt.bind(page.detectedLanguage, at: 8)
            try pageStmt.step()
        }
    }

    public static func find(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> FileContentRecord? {
        let stmt = try conn.prepare(
            """
            SELECT file_id, extractor_id, extractor_version, status, full_text,
                   page_count, character_count, warnings_json, file_revision_token, extracted_at
            FROM file_content
            WHERE file_id = ?;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        guard try stmt.step() else { return nil }
        guard
            let fileIDText = stmt.columnText(0),
            let parsedFileID = UUID(uuidString: fileIDText),
            let extractorID = stmt.columnText(1),
            let extractorVersion = stmt.columnText(2),
            let statusRaw = stmt.columnText(3),
            let status = ContentExtractionStatus(rawValue: statusRaw),
            let fullText = stmt.columnText(4),
            let pageCount = stmt.columnInt(5),
            let characterCount = stmt.columnInt(6),
            let revisionToken = stmt.columnText(8),
            let extractedAt = stmt.columnDate(9)
        else {
            return nil
        }

        var warnings: [String] = []
        if let warningsJSON = stmt.columnText(7),
            let decoded = try? JSONDecoder().decode([String].self, from: Data(warningsJSON.utf8))
        {
            warnings = decoded
        }

        return FileContentRecord(
            fileID: parsedFileID,
            extractorID: extractorID,
            extractorVersion: extractorVersion,
            status: status,
            fullText: fullText,
            pageCount: pageCount,
            characterCount: characterCount,
            warnings: warnings,
            fileRevisionToken: revisionToken,
            extractedAt: extractedAt
        )
    }

    /// Batch-fetches bounded leading text excerpts for a set of file IDs without loading full text blobs.
    public static func findExcerptsByFileIDs(
        _ fileIDs: [UUID],
        maxLength: Int = 600,
        on conn: SQLiteConnection
    ) throws -> [UUID: String] {
        let boundedLength = max(1, maxLength)
        var excerpts: [UUID: String] = [:]
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(fileIDs) { chunk, placeholders in
            let stmt = try conn.prepare(
                """
                SELECT file_id, SUBSTR(full_text, 1, ?)
                FROM file_content
                WHERE file_id IN (\(placeholders))
                  AND LENGTH(full_text) > 0;
                """
            )
            try stmt.bind(boundedLength, at: 1)
            try SQLiteBatchQuery.bindUUIDs(chunk, startingAt: 2, to: stmt)
            while try stmt.step() {
                guard let idText = stmt.columnText(0),
                    let fileID = UUID(uuidString: idText),
                    let excerpt = stmt.columnText(1),
                    !excerpt.isEmpty
                else {
                    continue
                }
                excerpts[fileID] = excerpt
            }
        }
        return excerpts
    }

    public static func listPages(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> [FilePageRecord] {
        let stmt = try conn.prepare(
            """
            SELECT id, file_id, page_number, label, source_kind, text,
                   recognition_level, detected_language
            FROM file_pages
            WHERE file_id = ?
            ORDER BY page_number ASC;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        var pages: [FilePageRecord] = []
        while try stmt.step() {
            if let record = decodePage(from: stmt) {
                pages.append(record)
            }
        }
        return pages
    }

    /// Batch-fetches `file_pages` rows across many file IDs in chunked queries (`M11` search optimization).
    public static func findPagesByFileIDs(
        _ fileIDs: [UUID],
        on conn: SQLiteConnection
    ) throws -> [UUID: [FilePageRecord]] {
        var result: [UUID: [FilePageRecord]] = [:]
        try SQLiteBatchQuery.forEachUniqueUUIDChunk(fileIDs) { chunk, placeholders in
            let stmt = try conn.prepare(
                """
                SELECT id, file_id, page_number, label, source_kind, text,
                       recognition_level, detected_language
                FROM file_pages
                WHERE file_id IN (\(placeholders))
                ORDER BY file_id ASC, page_number ASC;
                """
            )
            try SQLiteBatchQuery.bindUUIDs(chunk, to: stmt)
            while try stmt.step() {
                if let record = decodePage(from: stmt) {
                    result[record.fileID, default: []].append(record)
                }
            }
        }
        return result
    }

    private static func decodePage(from stmt: SQLiteStatement) -> FilePageRecord? {
        guard
            let idText = stmt.columnText(0),
            let id = UUID(uuidString: idText),
            let fileIDText = stmt.columnText(1),
            let parsedFileID = UUID(uuidString: fileIDText),
            let pageNumber = stmt.columnInt(2),
            let sourceKindRaw = stmt.columnText(4),
            let sourceKind = ExtractedSourceKind(rawValue: sourceKindRaw),
            let text = stmt.columnText(5)
        else {
            return nil
        }
        return FilePageRecord(
            id: id,
            fileID: parsedFileID,
            pageNumber: pageNumber,
            label: stmt.columnText(3),
            sourceKind: sourceKind,
            text: text,
            recognitionLevel: stmt.columnText(6),
            detectedLanguage: stmt.columnText(7)
        )
    }

    public static func count(
        status: ContentExtractionStatus? = nil,
        on conn: SQLiteConnection
    ) throws -> Int {
        if let status {
            let stmt = try conn.prepare("SELECT COUNT(*) FROM file_content WHERE status = ?;")
            try stmt.bind(status.rawValue, at: 1)
            guard try stmt.step(), let value = stmt.columnInt(0) else { return 0 }
            return value
        }
        return try conn.scalarInt("SELECT COUNT(*) FROM file_content;")
    }
}
