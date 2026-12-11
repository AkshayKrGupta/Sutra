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
        sortOrder: SearchSortOrder = .relevance,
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
            sortOrder: sortOrder,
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
        source: String = "manual",
        in db: SutraDatabase
    ) async throws -> [FileTagRecord] {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Tag name cannot be empty."
            )
        }
        return try await db.write { conn in
            guard try IndexedFileRepository.find(byID: fileID, on: conn) != nil else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage: "File is no longer in the Sutra index."
                )
            }
            try SearchIndexRepository.upsertTag(
                fileID: fileID,
                tag: trimmed,
                source: source,
                on: conn
            )
            return try SearchIndexRepository.listTagRecords(fileID: fileID, on: conn)
        }
    }

    /// Removes a tag from an indexed file and synchronizes its FTS5 search entry.
    public func removeTag(
        _ tag: String,
        fromFileID fileID: UUID,
        in db: SutraDatabase
    ) async throws -> [FileTagRecord] {
        try await db.write { conn in
            try SearchIndexRepository.removeTag(fileID: fileID, tag: tag, on: conn)
            return try SearchIndexRepository.listTagRecords(fileID: fileID, on: conn)
        }
    }

    /// Lists tags for a single indexed file.
    public func listTagRecords(
        forFileID fileID: UUID,
        in db: SutraDatabase
    ) async throws -> [FileTagRecord] {
        try await db.read { conn in
            try SearchIndexRepository.listTagRecords(fileID: fileID, on: conn)
        }
    }

    /// Lists distinct tags and active file counts across the index.
    public func listAllTags(
        limit: Int = 30,
        in db: SutraDatabase
    ) async throws -> [TagCountSummary] {
        try await db.read { conn in
            try SearchIndexRepository.listAllTagsWithCounts(limit: limit, on: conn)
        }
    }

    /// Lists all Smart Collections, optionally seeding defaults if never initialized.
    public func listSmartCollections(
        seedDefaultsIfNeeded: Bool = false,
        in db: SutraDatabase
    ) async throws -> [SmartCollection] {
        if seedDefaultsIfNeeded {
            _ = try await db.write { conn in
                try SmartCollectionRepository.seedStarterCollectionsIfNeeded(on: conn)
            }
        }
        return try await db.read { conn in
            try SmartCollectionRepository.listAll(on: conn)
        }
    }

    /// Creates or updates a Smart Collection after validating its filter query.
    public func saveSmartCollection(
        _ collection: SmartCollection,
        in db: SutraDatabase
    ) async throws -> [SmartCollection] {
        let trimmedName = collection.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuery = collection.rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Collection name cannot be empty."
            )
        }
        let parsed = try SearchQueryParser.parse(trimmedQuery)
        guard parsed.hasAnyCriteria else {
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "Smart Collection query must include at least one search term or filter."
            )
        }

        var normalized = collection
        normalized.name = trimmedName
        normalized.rawQuery = trimmedQuery
        normalized.updatedAt = Date()
        let recordToSave = normalized

        return try await db.write { conn in
            try SmartCollectionRepository.upsert(recordToSave, on: conn)
            return try SmartCollectionRepository.listAll(on: conn)
        }
    }

    /// Deletes a Smart Collection by UUID and returns the remaining list.
    public func deleteSmartCollection(
        id: UUID,
        in db: SutraDatabase
    ) async throws -> [SmartCollection] {
        try await db.write { conn in
            try SmartCollectionRepository.delete(id: id, on: conn)
            return try SmartCollectionRepository.listAll(on: conn)
        }
    }

    /// Executes a saved Smart Collection query against the index.
    public func runSmartCollection(
        _ collection: SmartCollection,
        sortOrder: SearchSortOrder = .relevance,
        limit: Int = 100,
        in db: SutraDatabase
    ) async throws -> SearchResponse {
        var folderOverride: String?
        if let rootID = collection.rootID {
            folderOverride = try await db.read { conn in
                try ScanRootRepository.find(byID: rootID, on: conn)?.path
            }
        }
        return try await search(
            rawQuery: collection.rawQuery,
            folderOverride: folderOverride,
            sortOrder: sortOrder,
            limit: limit,
            in: db
        )
    }
}
