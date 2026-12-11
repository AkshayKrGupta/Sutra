import Foundation
import SutraCore

/// Serializes normalized `[Float]` embedding vectors into compact little-endian BLOBs and back.
public enum VectorBlobCodec: Sendable {
    public static func encode(_ vector: [Float]) -> Data {
        var data = Data(capacity: vector.count * MemoryLayout<UInt32>.size)
        for element in vector {
            var bits = element.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
        return data
    }

    public static func decode(_ data: Data, expectedDimension: Int? = nil) -> [Float] {
        let stride = MemoryLayout<UInt32>.size
        guard data.count >= stride, data.count % stride == 0 else { return [] }
        let count = data.count / stride
        if let expectedDimension, expectedDimension != count {
            return []
        }
        var result: [Float] = []
        result.reserveCapacity(count)
        data.withUnsafeBytes { raw in
            for idx in 0..<count {
                let offset = idx * stride
                let bits = raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                result.append(Float(bitPattern: UInt32(littleEndian: bits)))
            }
        }
        return result
    }
}

/// Stored chunk record paired with owning active file metadata for hybrid retrieval (`M12`).
public struct ScopedChunkCandidate: Sendable {
    public let chunk: ContentChunkRecord
    public let fileID: UUID
    public let filename: String
    public let filePath: String
    public let vector: [Float]
}

/// Manages `content_chunks`, `chunk_embeddings`, and `chunks_fts` synchronization and queries (`M12`).
public enum ContentChunkRepository {
    public static func upsertChunks(
        fileID: UUID,
        chunks: [ContentChunkRecord],
        embeddings: [ChunkEmbeddingRecord],
        on conn: SQLiteConnection
    ) throws {
        try removeChunks(fileID: fileID, on: conn)
        guard !chunks.isEmpty else { return }

        let embeddingsByChunkID = Dictionary(
            uniqueKeysWithValues: embeddings.map { ($0.chunkID, $0) }
        )

        let chunkStmt = try conn.prepare(
            """
            INSERT INTO content_chunks (
                id, file_id, page_number, page_label, chunk_index,
                source_kind, text, token_count, file_revision_token
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        )
        let ftsStmt = try conn.prepare(
            "INSERT INTO chunks_fts (chunk_id, file_id, text) VALUES (?, ?, ?);"
        )
        let embStmt = try conn.prepare(
            """
            INSERT INTO chunk_embeddings (chunk_id, model_id, dimension, vector_blob)
            VALUES (?, ?, ?, ?);
            """
        )

        for chunk in chunks {
            try chunkStmt.bind(chunk.id.uuidString, at: 1)
            try chunkStmt.bind(chunk.fileID.uuidString, at: 2)
            try chunkStmt.bind(chunk.pageNumber, at: 3)
            try chunkStmt.bind(chunk.pageLabel, at: 4)
            try chunkStmt.bind(chunk.chunkIndex, at: 5)
            try chunkStmt.bind(chunk.sourceKind.rawValue, at: 6)
            try chunkStmt.bind(chunk.text, at: 7)
            try chunkStmt.bind(chunk.tokenCount, at: 8)
            try chunkStmt.bind(chunk.fileRevisionToken, at: 9)
            try chunkStmt.step()
            chunkStmt.reset()

            try ftsStmt.bind(chunk.id.uuidString, at: 1)
            try ftsStmt.bind(chunk.fileID.uuidString, at: 2)
            try ftsStmt.bind(chunk.text, at: 3)
            try ftsStmt.step()
            ftsStmt.reset()

            if let embedding = embeddingsByChunkID[chunk.id], !embedding.vector.isEmpty {
                try embStmt.bind(embedding.chunkID.uuidString, at: 1)
                try embStmt.bind(embedding.modelID, at: 2)
                try embStmt.bind(embedding.dimension, at: 3)
                try embStmt.bind(VectorBlobCodec.encode(embedding.vector), at: 4)
                try embStmt.step()
                embStmt.reset()
            }
        }
    }

    public static func removeChunks(fileID: UUID, on conn: SQLiteConnection) throws {
        let ftsStmt = try conn.prepare("DELETE FROM chunks_fts WHERE file_id = ?;")
        try ftsStmt.bind(fileID.uuidString, at: 1)
        try ftsStmt.step()

        let chunkStmt = try conn.prepare("DELETE FROM content_chunks WHERE file_id = ?;")
        try chunkStmt.bind(fileID.uuidString, at: 1)
        try chunkStmt.step()
    }

    public static func listChunks(
        fileID: UUID,
        on conn: SQLiteConnection
    ) throws -> [ContentChunkRecord] {
        let stmt = try conn.prepare(
            """
            SELECT id, file_id, page_number, page_label, chunk_index,
                   source_kind, text, token_count, file_revision_token
            FROM content_chunks
            WHERE file_id = ?
            ORDER BY page_number ASC, chunk_index ASC;
            """
        )
        try stmt.bind(fileID.uuidString, at: 1)
        var results: [ContentChunkRecord] = []
        while try stmt.step() {
            if let record = decodeChunk(from: stmt, startingAt: 0) {
                results.append(record)
            }
        }
        return results
    }

    public static func countChunks(on conn: SQLiteConnection) throws -> Int {
        try conn.scalarInt("SELECT COUNT(*) FROM content_chunks;")
    }

    /// Finds active extracted files lacking up-to-date `content_chunks` for their current revision.
    public static func findFileIDsNeedingChunkSync(
        limit: Int = 200,
        on conn: SQLiteConnection
    ) throws -> [UUID] {
        let stmt = try conn.prepare(
            """
            SELECT f.id
            FROM files f
            JOIN file_content fc ON fc.file_id = f.id
            WHERE f.status = 'active'
              AND fc.status IN ('extracted', 'partial')
              AND LENGTH(fc.full_text) > 0
              AND NOT EXISTS (
                  SELECT 1 FROM content_chunks cc
                  WHERE cc.file_id = f.id
                    AND cc.file_revision_token = f.revision_token
              )
            ORDER BY f.updated_at DESC
            LIMIT ?;
            """
        )
        try stmt.bind(max(1, limit), at: 1)
        var ids: [UUID] = []
        while try stmt.step() {
            if let text = stmt.columnText(0), let id = UUID(uuidString: text) {
                ids.append(id)
            }
        }
        return ids
    }

    /// Runs chunk-level FTS5 BM25 retrieval across active files (optionally restricted to `candidateFileIDs`).
    public static func searchChunksBM25(
        ftsMatchExpression: String,
        candidateFileIDs: Set<UUID>?,
        limit: Int = 24,
        on conn: SQLiteConnection
    ) throws -> [(chunk: ContentChunkRecord, filename: String, filePath: String)] {
        guard !ftsMatchExpression.isEmpty else { return [] }
        let stmt = try conn.prepare(
            """
            SELECT cc.id, cc.file_id, cc.page_number, cc.page_label, cc.chunk_index,
                   cc.source_kind, cc.text, cc.token_count, cc.file_revision_token,
                   f.filename, f.path
            FROM chunks_fts
            JOIN content_chunks cc ON cc.id = chunks_fts.chunk_id
            JOIN files f ON f.id = cc.file_id
            WHERE chunks_fts MATCH ?
              AND f.status = 'active'
              AND cc.file_revision_token = f.revision_token
            ORDER BY bm25(chunks_fts) ASC, cc.page_number ASC
            LIMIT ?;
            """
        )
        try stmt.bind(ftsMatchExpression, at: 1)
        try stmt.bind(max(limit * 4, 80), at: 2)

        var matches: [(ContentChunkRecord, String, String)] = []
        while try stmt.step() {
            guard let chunk = decodeChunk(from: stmt, startingAt: 0),
                let filename = stmt.columnText(9),
                let filePath = stmt.columnText(10)
            else {
                continue
            }
            if let candidateFileIDs, !candidateFileIDs.contains(chunk.fileID) {
                continue
            }
            matches.append((chunk, filename, filePath))
            if matches.count >= limit {
                break
            }
        }
        return matches
    }

    /// Loads chunk vectors matching the active file revision and current embedding `modelID`.
    public static func listScopedEmbeddings(
        modelID: String,
        candidateFileIDs: Set<UUID>?,
        limit: Int = 4_000,
        on conn: SQLiteConnection
    ) throws -> [ScopedChunkCandidate] {
        let stmt = try conn.prepare(
            """
            SELECT cc.id, cc.file_id, cc.page_number, cc.page_label, cc.chunk_index,
                   cc.source_kind, cc.text, cc.token_count, cc.file_revision_token,
                   f.filename, f.path, ce.dimension, ce.vector_blob
            FROM chunk_embeddings ce
            JOIN content_chunks cc ON cc.id = ce.chunk_id
            JOIN files f ON f.id = cc.file_id
            WHERE ce.model_id = ?
              AND f.status = 'active'
              AND cc.file_revision_token = f.revision_token
            LIMIT ?;
            """
        )
        try stmt.bind(modelID, at: 1)
        try stmt.bind(max(1, limit), at: 2)

        var results: [ScopedChunkCandidate] = []
        while try stmt.step() {
            guard let chunk = decodeChunk(from: stmt, startingAt: 0),
                let filename = stmt.columnText(9),
                let filePath = stmt.columnText(10),
                let dim = stmt.columnInt(11),
                let blob = stmt.columnData(12)
            else {
                continue
            }
            if let candidateFileIDs, !candidateFileIDs.contains(chunk.fileID) {
                continue
            }
            let vector = VectorBlobCodec.decode(blob, expectedDimension: dim)
            guard !vector.isEmpty else { continue }
            results.append(
                ScopedChunkCandidate(
                    chunk: chunk,
                    fileID: chunk.fileID,
                    filename: filename,
                    filePath: filePath,
                    vector: vector
                )
            )
        }
        return results
    }

    private static func decodeChunk(
        from stmt: SQLiteStatement,
        startingAt col: Int32
    ) -> ContentChunkRecord? {
        guard
            let idText = stmt.columnText(col),
            let id = UUID(uuidString: idText),
            let fileIDText = stmt.columnText(col + 1),
            let fileID = UUID(uuidString: fileIDText),
            let pageNumber = stmt.columnInt(col + 2),
            let chunkIndex = stmt.columnInt(col + 4),
            let sourceKindRaw = stmt.columnText(col + 5),
            let sourceKind = ExtractedSourceKind(rawValue: sourceKindRaw),
            let text = stmt.columnText(col + 6),
            let tokenCount = stmt.columnInt(col + 7),
            let revToken = stmt.columnText(col + 8)
        else {
            return nil
        }
        return ContentChunkRecord(
            id: id,
            fileID: fileID,
            pageNumber: pageNumber,
            pageLabel: stmt.columnText(col + 3),
            chunkIndex: chunkIndex,
            sourceKind: sourceKind,
            text: text,
            tokenCount: tokenCount,
            fileRevisionToken: revToken
        )
    }
}
