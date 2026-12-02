import Foundation
import SutraCore
import SutraPersistence

/// Shared search facade used by both CLI commands and GUI views (`ADR-028`).
public struct SearchService: Sendable {
    public init() {}

    /// Parses a raw query string (plus optional CLI/UI overrides) and executes deterministic FTS5 search.
    public func search(
        rawQuery: String,
        typeOverride: String? = nil,
        folderOverride: String? = nil,
        afterOverride: String? = nil,
        beforeOverride: String? = nil,
        scopeOverride: SearchSourceScope? = nil,
        limit: Int = 50,
        in db: SutraDatabase
    ) async throws -> SearchResponse {
        let query = try SearchQueryParser.parse(
            rawQuery,
            typeOverride: typeOverride,
            folderOverride: folderOverride,
            afterOverride: afterOverride,
            beforeOverride: beforeOverride,
            scopeOverride: scopeOverride,
            limit: limit
        )
        return try await search(query, in: db)
    }

    /// Executes a pre-parsed `SearchQuery` against SQLite FTS5 and metadata filters.
    public func search(
        _ query: SearchQuery,
        in db: SutraDatabase
    ) async throws -> SearchResponse {
        guard query.hasAnyCriteria else {
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "Search query is empty. Provide search terms or at least one filter (for example type:pdf)."
            )
        }

        let matchExpression = SearchQueryParser.buildFTSMatchExpression(for: query)
        let typePredicate = query.typeFilter.map(TypeFilterResolver.resolve)

        return try await db.read { conn in
            try SearchIndexRepository.search(
                query: query,
                ftsMatchExpression: matchExpression,
                typePredicate: typePredicate,
                on: conn
            )
        }
    }

    /// Attaches a normalized tag to an indexed file and synchronizes its FTS5 search entry.
    public func addTag(
        _ tag: String,
        toFileID fileID: UUID,
        in db: SutraDatabase
    ) async throws {
        try await db.write { conn in
            try SearchIndexRepository.upsertTag(fileID: fileID, tag: tag, on: conn)
        }
    }
}
