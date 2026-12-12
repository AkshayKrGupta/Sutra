import Foundation
import SutraCore
import SutraPersistence

/// Fuses chunk-level FTS5 BM25 ranking and local `Accelerate` embedding similarity via Reciprocal Rank Fusion (`M12`).
public struct HybridRetrievalService: Sendable {
    private static let questionStopWords: Set<String> = [
        "a", "an", "and", "are", "about", "can", "did", "do", "does", "find", "for", "from",
        "have", "has", "how", "i", "in", "is", "it", "me", "my", "of", "on", "or", "show",
        "tell", "that", "the", "this", "to", "what", "when", "where", "which", "who", "why",
        "with", "you", "your", "document", "documents", "file", "files",
    ]

    private let embedder: LocalEmbeddingService

    public init(embedder: LocalEmbeddingService = LocalEmbeddingService()) {
        self.embedder = embedder
    }

    /// Generates and persists page-aligned chunks and dense vectors inside an existing write transaction.
    public func indexFileChunks(
        file: IndexedFile,
        pages: [FilePageRecord],
        on conn: SQLiteConnection
    ) throws {
        let chunks = PageTextChunker.chunkPages(
            fileID: file.id,
            pages: pages,
            revisionToken: file.identity.revisionToken
        )
        let embeddings: [ChunkEmbeddingRecord] = chunks.compactMap { chunk in
            let vector = embedder.embed(chunk.text)
            guard !vector.isEmpty else { return nil }
            return ChunkEmbeddingRecord(
                chunkID: chunk.id,
                modelID: embedder.activeModelID,
                vector: vector
            )
        }
        try ContentChunkRepository.upsertChunks(
            fileID: file.id,
            chunks: chunks,
            embeddings: embeddings,
            on: conn
        )
    }

    /// Indexes chunks for any active extracted files lacking up-to-date `content_chunks` rows.
    @discardableResult
    public func syncPendingExtractedFiles(
        limit: Int = 100,
        in database: SutraDatabase
    ) async throws -> Int {
        let pendingIDs = try await database.read { conn in
            try ContentChunkRepository.findFileIDsNeedingChunkSync(limit: limit, on: conn)
        }
        guard !pendingIDs.isEmpty else { return 0 }

        return try await database.write { conn in
            let filesByID = try IndexedFileRepository.findByFileIDs(pendingIDs, on: conn)
            let pagesByFileID = try FileContentRepository.findPagesByFileIDs(pendingIDs, on: conn)
            var synced = 0
            for fileID in pendingIDs {
                guard let file = filesByID[fileID], file.status == .active else { continue }
                let pages = pagesByFileID[fileID] ?? []
                guard !pages.isEmpty else { continue }
                try indexFileChunks(file: file, pages: pages, on: conn)
                synced += 1
            }
            return synced
        }
    }

    /// Retrieves top-K grounded passage chunks combining chunk BM25 and vector similarity via RRF.
    public func retrieve(
        question: String,
        rootID: UUID? = nil,
        folderFilter: String? = nil,
        typeFilter: String? = nil,
        tagFilter: String? = nil,
        limit: Int = 8,
        in database: SutraDatabase
    ) async throws -> [RetrievedPassageChunk] {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // If caller holds a read-write DB, keep chunk coverage fresh automatically.
        if await database.mode == .readWrite {
            _ = try? await syncPendingExtractedFiles(limit: 120, in: database)
        }

        let boundedLimit = max(1, min(limit, 12))
        let ftsExpr = Self.buildChunkFTSExpression(from: trimmed)
        let queryVector = embedder.embed(trimmed)
        let typePredicate = typeFilter.map(TypeFilterResolver.resolve)
        let activeModelID = embedder.activeModelID

        return try await database.read { conn in
            let scopeFileIDs = try resolveScopedFileIDs(
                rootID: rootID,
                folderFilter: folderFilter,
                typePredicate: typePredicate,
                tagFilter: tagFilter,
                on: conn
            )
            if let scopeFileIDs, scopeFileIDs.isEmpty {
                return []
            }

            let bm25Hits =
                if let ftsExpr {
                    try ContentChunkRepository.searchChunksBM25(
                        ftsMatchExpression: ftsExpr,
                        candidateFileIDs: scopeFileIDs,
                        limit: boundedLimit * 3,
                        on: conn
                    )
                } else {
                    [(chunk: ContentChunkRecord, filename: String, filePath: String)]()
                }

            let vectorCandidates = try ContentChunkRepository.listScopedEmbeddings(
                modelID: activeModelID,
                candidateFileIDs: scopeFileIDs,
                limit: 4_000,
                on: conn
            )

            let scoredVectors: [(candidate: ScopedChunkCandidate, similarity: Float)] =
                queryVector.isEmpty
                ? []
                : vectorCandidates.compactMap { item in
                    let sim = LocalEmbeddingService.cosineSimilarity(queryVector, item.vector)
                    guard sim > 0.08 else { return nil }
                    return (item, sim)
                }
                .sorted { lhs, rhs in
                    if lhs.similarity != rhs.similarity {
                        return lhs.similarity > rhs.similarity
                    }
                    return lhs.candidate.filePath < rhs.candidate.filePath
                }

            // Fallback to transient page scoring if read-only DB has unchunked extracted legacy files.
            if bm25Hits.isEmpty && scoredVectors.isEmpty {
                let needsSync = try ContentChunkRepository.findFileIDsNeedingChunkSync(
                    limit: 1, on: conn)
                if !needsSync.isEmpty {
                    return try fallbackPageRetrieval(
                        question: trimmed,
                        queryVector: queryVector,
                        scopeFileIDs: scopeFileIDs,
                        limit: boundedLimit,
                        on: conn
                    )
                }
                return []
            }

            return fuseRRF(
                bm25Hits: bm25Hits,
                vectorHits: Array(scoredVectors.prefix(boundedLimit * 3)),
                limit: boundedLimit
            )
        }
    }

    // MARK: - Helpers

    private func fuseRRF(
        bm25Hits: [(chunk: ContentChunkRecord, filename: String, filePath: String)],
        vectorHits: [(candidate: ScopedChunkCandidate, similarity: Float)],
        limit: Int
    ) -> [RetrievedPassageChunk] {
        let k = 60.0
        var fused:
            [UUID: (
                chunk: ContentChunkRecord,
                filename: String,
                filePath: String,
                score: Double,
                bm25Rank: Int?,
                semanticRank: Int?
            )] = [:]

        for (idx, item) in bm25Hits.enumerated() {
            let rank = idx + 1
            let contribution = 1.0 / (k + Double(rank))
            fused[item.chunk.id] = (
                item.chunk, item.filename, item.filePath, contribution, rank, nil
            )
        }

        for (idx, item) in vectorHits.enumerated() {
            let rank = idx + 1
            let contribution = 1.0 / (k + Double(rank))
            if var existing = fused[item.candidate.chunk.id] {
                existing.score += contribution
                existing.semanticRank = rank
                fused[item.candidate.chunk.id] = existing
            } else {
                fused[item.candidate.chunk.id] = (
                    item.candidate.chunk,
                    item.candidate.filename,
                    item.candidate.filePath,
                    contribution,
                    nil,
                    rank
                )
            }
        }

        return fused.values
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.filePath != rhs.filePath { return lhs.filePath < rhs.filePath }
                return lhs.chunk.pageNumber < rhs.chunk.pageNumber
            }
            .prefix(limit)
            .map { entry in
                RetrievedPassageChunk(
                    chunkID: entry.chunk.id,
                    fileID: entry.chunk.fileID,
                    filename: entry.filename,
                    filePath: entry.filePath,
                    pageNumber: entry.chunk.pageNumber,
                    pageLabel: entry.chunk.pageLabel,
                    sourceKind: entry.chunk.sourceKind,
                    excerpt: entry.chunk.text,
                    hybridScore: (entry.score * 10_000).rounded() / 10_000,
                    bm25Rank: entry.bm25Rank,
                    semanticRank: entry.semanticRank
                )
            }
    }

    private func resolveScopedFileIDs(
        rootID: UUID?,
        folderFilter: String?,
        typePredicate: SearchFilterPredicate?,
        tagFilter: String?,
        on conn: SQLiteConnection
    ) throws -> Set<UUID>? {
        guard rootID != nil || folderFilter != nil || typePredicate != nil || tagFilter != nil
        else {
            return nil
        }

        var clauses = ["f.status = 'active'"]
        var textBindings: [String] = []

        if let rootID {
            clauses.append("f.root_id = ?")
            textBindings.append(rootID.uuidString)
        }
        if let folderFilter, !folderFilter.isEmpty {
            clauses.append("LOWER(f.path) LIKE ?")
            textBindings.append("%\(folderFilter.lowercased())%")
        }
        if let typePredicate {
            var typeParts: [String] = []
            for ext in typePredicate.extensions {
                typeParts.append("LOWER(f.file_extension) = ?")
                textBindings.append(ext.lowercased())
            }
            for prefix in typePredicate.utiPrefixes {
                typeParts.append("LOWER(f.uti) LIKE ?")
                textBindings.append(prefix.lowercased() + "%")
            }
            if !typeParts.isEmpty {
                clauses.append("(\(typeParts.joined(separator: " OR ")))")
            }
        }
        if let tagFilter, !tagFilter.isEmpty {
            clauses.append(
                """
                EXISTS (
                    SELECT 1 FROM file_tags ft
                    WHERE ft.file_id = f.id AND LOWER(ft.tag) = ?
                )
                """
            )
            textBindings.append(tagFilter.lowercased())
        }

        let stmt = try conn.prepare(
            "SELECT f.id FROM files f WHERE \(clauses.joined(separator: " AND "));"
        )
        for (idx, val) in textBindings.enumerated() {
            try stmt.bind(val, at: Int32(idx + 1))
        }
        var result: Set<UUID> = []
        while try stmt.step() {
            if let text = stmt.columnText(0), let id = UUID(uuidString: text) {
                result.insert(id)
            }
        }
        return result
    }

    private func fallbackPageRetrieval(
        question: String,
        queryVector: [Float],
        scopeFileIDs: Set<UUID>?,
        limit: Int,
        on conn: SQLiteConnection
    ) throws -> [RetrievedPassageChunk] {
        let terms = Self.extractSearchTerms(from: question)
        let candidateQuery = SearchQuery(
            rawQuery: terms.joined(separator: " "),
            terms: terms,
            limit: 40
        )
        let ftsExpr = terms.isEmpty ? nil : terms.map { "\"\($0)\"*" }.joined(separator: " OR ")
        let searchResp = try SearchIndexRepository.search(
            query: candidateQuery,
            ftsMatchExpression: ftsExpr,
            typePredicate: nil,
            on: conn
        )
        let matchedFiles = searchResp.results.map(\.file).filter {
            scopeFileIDs?.contains($0.id) ?? true
        }
        let filesByID = Dictionary(uniqueKeysWithValues: matchedFiles.map { ($0.id, $0) })
        let pagesByFileID = try FileContentRepository.findPagesByFileIDs(
            matchedFiles.map(\.id),
            on: conn
        )

        var passages: [RetrievedPassageChunk] = []
        for (fileID, pages) in pagesByFileID {
            guard let file = filesByID[fileID] else { continue }
            for page in pages
            where !page.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let vec = embedder.embed(page.text)
                let sim =
                    queryVector.isEmpty
                    ? 0 : LocalEmbeddingService.cosineSimilarity(queryVector, vec)
                passages.append(
                    RetrievedPassageChunk(
                        chunkID: page.id,
                        fileID: file.id,
                        filename: file.filename,
                        filePath: file.path,
                        pageNumber: page.pageNumber,
                        pageLabel: page.label,
                        sourceKind: page.sourceKind,
                        excerpt: String(page.text.prefix(1200)),
                        hybridScore: Double(max(0.01, sim)),
                        bm25Rank: nil,
                        semanticRank: nil
                    )
                )
            }
        }
        return Array(passages.sorted { $0.hybridScore > $1.hybridScore }.prefix(limit))
    }

    public static func extractSearchTerms(from question: String) -> [String] {
        let raw =
            question
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !questionStopWords.contains($0) }
        var seen: Set<String> = []
        var unique: [String] = []
        for token in raw where !seen.contains(token) {
            seen.insert(token)
            unique.append(token)
        }
        return Array(unique.prefix(8))
    }

    static func buildChunkFTSExpression(from question: String) -> String? {
        let terms = extractSearchTerms(from: question)
        guard !terms.isEmpty else { return nil }
        return terms.map { token in
            let escaped = token.replacingOccurrences(of: "\"", with: "")
            return "\"\(escaped)\"*"
        }.joined(separator: " OR ")
    }
}
