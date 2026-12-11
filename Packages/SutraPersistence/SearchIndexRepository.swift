import Foundation
import SutraCore

/// Parameterized filter criteria resolved by `SutraSearch` for SQLite execution.
public struct SearchFilterPredicate: Sendable, Equatable {
    public let extensions: [String]
    public let utiPrefixes: [String]

    public init(extensions: [String] = [], utiPrefixes: [String] = []) {
        self.extensions = extensions
        self.utiPrefixes = utiPrefixes
    }
}

/// Manages FTS5 index synchronization, tags, and BM25 + metadata search queries.
public enum SearchIndexRepository {
    /// Rebuilds the FTS5 index entry for a single file from `files`, `file_pages`, and `file_tags`.
    public static func syncFile(fileID: UUID, on conn: SQLiteConnection) throws {
        try removeFile(fileID: fileID, on: conn)

        guard let file = try IndexedFileRepository.find(byID: fileID, on: conn),
            file.status == .active
        else {
            return
        }

        let pages = try FileContentRepository.listPages(fileID: fileID, on: conn)
        let extractedText =
            pages
            .filter { $0.sourceKind != .ocrImage && $0.sourceKind != .ocrPDFPage }
            .map(\.text)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let ocrText =
            pages
            .filter { $0.sourceKind == .ocrImage || $0.sourceKind == .ocrPDFPage }
            .map(\.text)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let tagsText = try listTags(fileID: fileID, on: conn).joined(separator: " ")

        let insertStmt = try conn.prepare(
            """
            INSERT INTO search_index_fts (
                file_id, filename, file_extension, path, extracted_text, ocr_text, tags_text
            ) VALUES (?, ?, ?, ?, ?, ?, ?);
            """
        )
        try insertStmt.bind(file.id.uuidString, at: 1)
        try insertStmt.bind(file.filename, at: 2)
        try insertStmt.bind(file.fileExtension, at: 3)
        try insertStmt.bind(file.path, at: 4)
        try insertStmt.bind(extractedText, at: 5)
        try insertStmt.bind(ocrText, at: 6)
        try insertStmt.bind(tagsText, at: 7)
        try insertStmt.step()
    }

    public static func removeFile(fileID: UUID, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare("DELETE FROM search_index_fts WHERE file_id = ?;")
        try stmt.bind(fileID.uuidString, at: 1)
        try stmt.step()
    }

    public static func removeFiles(forRootID rootID: UUID, on conn: SQLiteConnection) throws {
        let stmt = try conn.prepare(
            """
            DELETE FROM search_index_fts
            WHERE file_id IN (SELECT id FROM files WHERE root_id = ?);
            """
        )
        try stmt.bind(rootID.uuidString, at: 1)
        try stmt.step()
    }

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

    /// Executes a validated `SearchQuery` using bound FTS5 + metadata SQL parameters.
    public static func search(
        query: SearchQuery,
        ftsMatchExpression: String?,
        typePredicate: SearchFilterPredicate?,
        on conn: SQLiteConnection
    ) throws -> SearchResponse {
        let startedAt = ContinuousClock.now
        var whereClauses: [String] = ["f.status = 'active'"]
        var bindings: [SQLBindValue] = []

        let hasFTS = ftsMatchExpression != nil
        if let ftsMatchExpression {
            whereClauses.append("search_index_fts MATCH ?")
            bindings.append(.text(ftsMatchExpression))
        }

        if let typePredicate {
            var typeParts: [String] = []
            if !typePredicate.extensions.isEmpty {
                let placeholders = typePredicate.extensions.map { _ in "?" }.joined(separator: ", ")
                typeParts.append("LOWER(f.file_extension) IN (\(placeholders))")
                for ext in typePredicate.extensions {
                    bindings.append(.text(ext.lowercased()))
                }
            }
            for prefix in typePredicate.utiPrefixes {
                typeParts.append("LOWER(f.uti) LIKE ?")
                bindings.append(.text(prefix.lowercased() + "%"))
            }
            if !typeParts.isEmpty {
                whereClauses.append("(\(typeParts.joined(separator: " OR ")))")
            }
        }

        if let folderFilter = query.folderFilter, !folderFilter.isEmpty {
            whereClauses.append("LOWER(f.path) LIKE ? ESCAPE '\\'")
            let escaped = escapeLikePattern(folderFilter.lowercased())
            bindings.append(.text("%\(escaped)%"))
        }

        if let afterDate = query.afterDate {
            whereClauses.append("COALESCE(f.modified_at, f.indexed_at) >= ?")
            bindings.append(.double(afterDate.timeIntervalSince1970))
        }

        if let beforeDate = query.beforeDate {
            whereClauses.append("COALESCE(f.modified_at, f.indexed_at) < ?")
            bindings.append(.double(beforeDate.timeIntervalSince1970))
        }

        if let sizeFilter = query.sizeFilter {
            let opSQL =
                switch sizeFilter.comparison {
                case .greaterThan: ">"
                case .greaterThanOrEqual: ">="
                case .lessThan: "<"
                case .lessThanOrEqual: "<="
                case .equal: "="
                }
            whereClauses.append("f.size_bytes \(opSQL) ?")
            bindings.append(.int64(sizeFilter.bytes))
        }

        if let tagFilter = query.tagFilter, !tagFilter.isEmpty {
            whereClauses.append(
                """
                EXISTS (
                    SELECT 1 FROM file_tags ft
                    WHERE ft.file_id = f.id AND LOWER(ft.tag) = ?
                )
                """
            )
            bindings.append(.text(tagFilter.lowercased()))
        }

        if !hasFTS {
            switch query.sourceScope {
            case .ocr:
                whereClauses.append(
                    """
                    EXISTS (
                        SELECT 1 FROM file_pages fp
                        WHERE fp.file_id = f.id
                          AND fp.source_kind IN ('ocrImage', 'ocrPDFPage')
                          AND LENGTH(fp.text) > 0
                    )
                    """
                )
            case .content:
                whereClauses.append(
                    """
                    EXISTS (
                        SELECT 1 FROM file_pages fp
                        WHERE fp.file_id = f.id
                          AND fp.source_kind NOT IN ('ocrImage', 'ocrPDFPage')
                          AND LENGTH(fp.text) > 0
                    )
                    """
                )
            case .all, .filename:
                break
            }
        }

        let whereSQL = whereClauses.joined(separator: " AND ")
        let joinSQL =
            hasFTS
            ? "JOIN search_index_fts ON search_index_fts.file_id = f.id"
            : ""

        let scoreSQL: String
        let filenameSnippetSQL: String
        let extractedSnippetSQL: String
        let ocrSnippetSQL: String
        let tagsSnippetSQL: String

        if hasFTS {
            // BM25 returns negative numbers where more negative == better match; negate for descending score.
            scoreSQL =
                "(-bm25(search_index_fts, 0.0, 10.0, 4.0, 2.0, 1.5, 1.5, 5.0))"
            filenameSnippetSQL = "snippet(search_index_fts, 1, '[', ']', '…', 10)"
            extractedSnippetSQL = "snippet(search_index_fts, 4, '[', ']', '…', 14)"
            ocrSnippetSQL = "snippet(search_index_fts, 5, '[', ']', '…', 14)"
            tagsSnippetSQL = "snippet(search_index_fts, 6, '[', ']', '…', 8)"
        } else {
            scoreSQL = "0.0"
            filenameSnippetSQL = "NULL"
            extractedSnippetSQL = "NULL"
            ocrSnippetSQL = "NULL"
            tagsSnippetSQL = "NULL"
        }

        let orderSQL: String =
            switch query.sortOrder {
            case .relevance:
                hasFTS
                    ? "score DESC, COALESCE(f.modified_at, f.indexed_at) DESC, f.path ASC"
                    : "COALESCE(f.modified_at, f.indexed_at) DESC, f.path ASC"
            case .modifiedDescending:
                "COALESCE(f.modified_at, f.indexed_at) DESC, f.path ASC"
            case .sizeDescending:
                "f.size_bytes DESC, f.path ASC"
            case .nameAscending:
                "LOWER(f.filename) ASC, f.path ASC"
            }

        let countSQL = """
            SELECT COUNT(*)
            FROM files f
            \(joinSQL)
            WHERE \(whereSQL);
            """
        let countStmt = try conn.prepare(countSQL)
        try bindAll(bindings, to: countStmt)
        let totalMatched =
            if try countStmt.step(), let val = countStmt.columnInt(0) {
                val
            } else {
                0
            }

        let selectSQL = """
            SELECT \(IndexedFileRepository.summarySelectColumnsSQL),
                   \(scoreSQL) AS score,
                   \(filenameSnippetSQL) AS fname_snippet,
                   \(extractedSnippetSQL) AS body_snippet,
                   \(ocrSnippetSQL) AS ocr_snippet,
                   \(tagsSnippetSQL) AS tags_snippet
            FROM files f
            \(joinSQL)
            LEFT JOIN file_metadata m ON m.file_id = f.id
            WHERE \(whereSQL)
            ORDER BY \(orderSQL)
            LIMIT ?;
            """

        let stmt = try conn.prepare(selectSQL)
        let nextIndex = try bindAll(bindings, to: stmt)
        try stmt.bind(max(1, min(query.limit, 500)), at: nextIndex)

        var rawRows: [RawSearchRow] = []
        while try stmt.step() {
            guard let summary = IndexedFileRepository.decodeSummary(from: stmt) else { continue }
            rawRows.append(
                RawSearchRow(
                    summary: summary,
                    rawScore: stmt.columnDouble(22) ?? 0.0,
                    fnameSnippet: stmt.columnText(23),
                    bodySnippet: stmt.columnText(24),
                    ocrSnippet: stmt.columnText(25),
                    tagsSnippet: stmt.columnText(26)
                )
            )
        }

        let pageLookupIDs = rawRows.compactMap { row in
            needsPageMatchLookup(row: row, query: query) ? row.summary.file.id : nil
        }
        let pagesByFileID =
            pageLookupIDs.isEmpty
            ? [:]
            : try FileContentRepository.findPagesByFileIDs(pageLookupIDs, on: conn)

        var hits: [SearchResult] = []
        hits.reserveCapacity(rawRows.count)
        for row in rawRows {
            let matchInfo = resolveMatchContext(
                file: row.summary.file,
                query: query,
                filenameSnippet: row.fnameSnippet,
                extractedSnippet: row.bodySnippet,
                ocrSnippet: row.ocrSnippet,
                tagsSnippet: row.tagsSnippet,
                pagesByFileID: pagesByFileID
            )

            let adjustedScore = computeAdjustedScore(
                baseScore: row.rawScore,
                file: row.summary.file,
                query: query,
                matchSource: matchInfo.source
            )

            hits.append(
                SearchResult(
                    file: row.summary.file,
                    metadata: row.summary.metadata,
                    score: adjustedScore,
                    snippet: matchInfo.snippet,
                    matchSource: matchInfo.source,
                    matchedPageNumber: matchInfo.pageNumber,
                    matchedPageLabel: matchInfo.pageLabel
                )
            )
        }

        if query.sortOrder == .relevance {
            // Re-sort after applying filename/exact-match adjustments.
            hits.sort { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.file.path < rhs.file.path
            }
        }

        let elapsed = ContinuousClock.now - startedAt
        let ms =
            Double(elapsed.components.seconds) * 1_000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0

        return SearchResponse(
            query: query,
            results: hits,
            totalMatchedCount: totalMatched,
            durationMilliseconds: (ms * 100).rounded() / 100
        )
    }

    // MARK: - Private Helpers

    private enum SQLBindValue {
        case text(String)
        case int64(Int64)
        case double(Double)
    }

    @discardableResult
    private static func bindAll(_ values: [SQLBindValue], to stmt: SQLiteStatement) throws -> Int32
    {
        var index: Int32 = 1
        for value in values {
            switch value {
            case .text(let s):
                try stmt.bind(s, at: index)
            case .int64(let i):
                try stmt.bind(i, at: index)
            case .double(let d):
                try stmt.bind(d, at: index)
            }
            index += 1
        }
        return index
    }

    private static func escapeLikePattern(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private struct RawSearchRow {
        let summary: IndexedFileSummary
        let rawScore: Double
        let fnameSnippet: String?
        let bodySnippet: String?
        let ocrSnippet: String?
        let tagsSnippet: String?
    }

    private struct MatchContext {
        let source: SearchMatchSource
        let snippet: String?
        let pageNumber: Int?
        let pageLabel: String?
    }

    private static func needsPageMatchLookup(row: RawSearchRow, query: SearchQuery) -> Bool {
        guard query.hasTextQuery else { return false }
        let hasOCR = row.ocrSnippet?.contains("[") == true
        let hasBody = row.bodySnippet?.contains("[") == true
        if query.sourceScope == .ocr || hasOCR || hasBody {
            return true
        }
        return false
    }

    private static func resolveMatchContext(
        file: IndexedFile,
        query: SearchQuery,
        filenameSnippet: String?,
        extractedSnippet: String?,
        ocrSnippet: String?,
        tagsSnippet: String?,
        pagesByFileID: [UUID: [FilePageRecord]]
    ) -> MatchContext {
        guard query.hasTextQuery else {
            let fallbackSource: SearchMatchSource =
                if query.tagFilter != nil {
                    .tag
                } else if query.sourceScope == .ocr {
                    .ocrText
                } else {
                    .metadata
                }
            return MatchContext(
                source: fallbackSource,
                snippet: nil,
                pageNumber: nil,
                pageLabel: nil
            )
        }

        let lowerTerms = (query.terms + query.phraseTerms).map { $0.lowercased() }
        let filenameMatches =
            (filenameSnippet?.contains("[") == true)
            || lowerTerms.contains(where: { file.filename.lowercased().contains($0) })

        let hasOCRSnippet = ocrSnippet?.contains("[") == true
        let hasBodySnippet = extractedSnippet?.contains("[") == true
        let hasTagsSnippet = tagsSnippet?.contains("[") == true
        let cachedPages = pagesByFileID[file.id] ?? []

        if query.sourceScope == .ocr || (hasOCRSnippet && !hasBodySnippet && !filenameMatches) {
            let pageInfo = findMatchingPage(
                in: cachedPages,
                terms: lowerTerms,
                ocrOnly: true
            )
            return MatchContext(
                source: .ocrText,
                snippet: cleanSnippet(ocrSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if query.sourceScope == .filename || (filenameMatches && !hasBodySnippet && !hasOCRSnippet)
        {
            return MatchContext(
                source: .filename,
                snippet: cleanSnippet(filenameSnippet) ?? file.filename,
                pageNumber: nil,
                pageLabel: nil
            )
        }

        if hasBodySnippet {
            let pageInfo = findMatchingPage(
                in: cachedPages,
                terms: lowerTerms,
                ocrOnly: false
            )
            return MatchContext(
                source: .extractedText,
                snippet: cleanSnippet(extractedSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if hasOCRSnippet {
            let pageInfo = findMatchingPage(
                in: cachedPages,
                terms: lowerTerms,
                ocrOnly: true
            )
            return MatchContext(
                source: .ocrText,
                snippet: cleanSnippet(ocrSnippet) ?? pageInfo?.preview,
                pageNumber: pageInfo?.pageNumber,
                pageLabel: pageInfo?.label
            )
        }

        if hasTagsSnippet {
            return MatchContext(
                source: .tag,
                snippet: cleanSnippet(tagsSnippet),
                pageNumber: nil,
                pageLabel: nil
            )
        }

        if filenameMatches {
            return MatchContext(
                source: .filename,
                snippet: cleanSnippet(filenameSnippet) ?? file.filename,
                pageNumber: nil,
                pageLabel: nil
            )
        }

        return MatchContext(
            source: query.tagFilter != nil ? .tag : .metadata,
            snippet: nil,
            pageNumber: nil,
            pageLabel: nil
        )
    }

    private static func cleanSnippet(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed =
            raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func findMatchingPage(
        in pages: [FilePageRecord],
        terms: [String],
        ocrOnly: Bool
    ) -> (pageNumber: Int, label: String?, preview: String)? {
        let filtered = pages.filter { page in
            let isOCR = page.sourceKind == .ocrImage || page.sourceKind == .ocrPDFPage
            return ocrOnly ? isOCR : !isOCR
        }
        for page in filtered {
            let lowerText = page.text.lowercased()
            if terms.contains(where: { lowerText.contains($0) }) {
                let preview = String(page.text.prefix(160))
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (page.pageNumber, page.label, preview)
            }
        }
        return nil
    }

    private static func computeAdjustedScore(
        baseScore: Double,
        file: IndexedFile,
        query: SearchQuery,
        matchSource: SearchMatchSource
    ) -> Double {
        var score = baseScore
        if matchSource == .filename {
            score += 2.0
        }
        let lowerFilename = file.filename.lowercased()
        let stem = URL(fileURLWithPath: file.filename).deletingPathExtension().lastPathComponent
            .lowercased()
        for term in query.terms {
            let lowerTerm = term.lowercased()
            if lowerFilename == lowerTerm || stem == lowerTerm {
                score += 10.0
            } else if lowerFilename.hasPrefix(lowerTerm) {
                score += 3.0
            }
        }
        return (score * 10_000).rounded() / 10_000
    }
}
