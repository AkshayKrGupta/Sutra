import Foundation
import SutraCore

extension SearchIndexRepository {
    public static func upsertTag(
        fileID: UUID,
        tag: String,
        source: String = "manual",
        now: Date = Date(),
        on conn: SQLiteConnection
    ) throws {
        let normalizedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTag.isEmpty else { return }

        let stmt = try conn.prepare(
            """
            INSERT INTO file_tags (file_id, tag, source, created_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(file_id, tag) DO UPDATE SET source = excluded.source;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        try stmt.bind(normalizedTag, at: 2)
        try stmt.bind(source, at: 3)
        try stmt.bind(now, at: 4)
        try stmt.step()

        try syncFile(fileID: fileID, on: conn)
    }

    public static func removeTag(
        fileID: UUID,
        tag: String,
        on conn: SQLiteConnection
    ) throws {
        let normalizedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedTag.isEmpty else { return }

        let stmt = try conn.prepare(
            "DELETE FROM file_tags WHERE file_id = ? AND LOWER(tag) = ?;"
        )
        try stmt.bind(fileID.uuidString, at: 1)
        try stmt.bind(normalizedTag, at: 2)
        try stmt.step()

        try syncFile(fileID: fileID, on: conn)
    }

    public static func listTags(fileID: UUID, on conn: SQLiteConnection) throws -> [String] {
        let stmt = try conn.prepare(
            "SELECT tag FROM file_tags WHERE file_id = ? ORDER BY tag ASC;"
        )
        try stmt.bind(fileID.uuidString, at: 1)
        var tags: [String] = []
        while try stmt.step() {
            if let tag = stmt.columnText(0) {
                tags.append(tag)
            }
        }
        return tags
    }

    public static func listTagRecords(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> [FileTagRecord] {
        let stmt = try conn.prepare(
            "SELECT file_id, tag, source, created_at FROM file_tags WHERE file_id = ? ORDER BY tag ASC;"
        )
        try stmt.bind(fileID.uuidString, at: 1)
        var records: [FileTagRecord] = []
        while try stmt.step() {
            guard let idText = stmt.columnText(0),
                let parsedFileID = UUID(uuidString: idText),
                let tag = stmt.columnText(1),
                let source = stmt.columnText(2),
                let createdAt = stmt.columnDate(3)
            else {
                continue
            }
            records.append(
                FileTagRecord(
                    fileID: parsedFileID,
                    tag: tag,
                    source: source,
                    createdAt: createdAt
                )
            )
        }
        return records
    }

    public static func listAllTagsWithCounts(
        limit: Int = 30,
        on conn: SQLiteConnection
    ) throws -> [TagCountSummary] {
        let stmt = try conn.prepare(
            """
            SELECT LOWER(ft.tag) AS tag_name, COUNT(DISTINCT ft.file_id) AS file_count
            FROM file_tags ft
            JOIN files f ON f.id = ft.file_id
            WHERE f.status = 'active'
            GROUP BY tag_name
            ORDER BY file_count DESC, tag_name ASC
            LIMIT ?;
            """
        )
        try stmt.bind(max(1, limit), at: 1)
        var summaries: [TagCountSummary] = []
        while try stmt.step() {
            guard let tag = stmt.columnText(0), let count = stmt.columnInt(1) else { continue }
            summaries.append(TagCountSummary(tag: tag, fileCount: count))
        }
        return summaries
    }

    public static func topFileExtensions(
        limit: Int = 6,
        on conn: SQLiteConnection
    ) throws -> [String] {
        let stmt = try conn.prepare(
            """
            SELECT LOWER(file_extension) AS ext, COUNT(*) AS cnt
            FROM files
            WHERE status = 'active' AND LENGTH(file_extension) > 0
            GROUP BY ext
            ORDER BY cnt DESC, ext ASC
            LIMIT ?;
            """
        )
        try stmt.bind(max(1, limit), at: 1)
        var extensions: [String] = []
        while try stmt.step() {
            if let ext = stmt.columnText(0), !ext.isEmpty {
                extensions.append(ext)
            }
        }
        return extensions
    }

    public static func indexedDocumentCount(on conn: SQLiteConnection) throws -> Int {
        try conn.scalarInt("SELECT COUNT(*) FROM search_index_fts;")
    }

    public static func isFTS5Available(on conn: SQLiteConnection) throws -> Bool {
        let stmt = try conn.prepare(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='search_index_fts';"
        )
        return try stmt.step()
    }
}
