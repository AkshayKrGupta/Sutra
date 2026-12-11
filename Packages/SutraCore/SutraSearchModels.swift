import Foundation

/// Restricts where text terms are matched during search.
public enum SearchSourceScope: String, Sendable, Codable, Equatable, CaseIterable {
    case all
    case filename
    case content
    case ocr
}

/// Ordering applied to search results in Main Search and CLI.
public enum SearchSortOrder: String, Sendable, Codable, Equatable, CaseIterable, Identifiable {
    case relevance
    case modifiedDescending
    case sizeDescending
    case nameAscending

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .relevance: "Relevance"
        case .modifiedDescending: "Newest Modified"
        case .sizeDescending: "Largest Size"
        case .nameAscending: "Name (A–Z)"
        }
    }
}

/// Comparison operator for `size:` search filters.
public enum SearchSizeOperator: String, Sendable, Codable, Equatable {
    case greaterThan = ">"
    case greaterThanOrEqual = ">="
    case lessThan = "<"
    case lessThanOrEqual = "<="
    case equal = "="
}

/// Typed size filter predicate parsed from `size:` expressions.
public struct SearchSizeFilter: Sendable, Codable, Equatable {
    public let comparison: SearchSizeOperator
    public let bytes: Int64

    public init(comparison: SearchSizeOperator, bytes: Int64) {
        self.comparison = comparison
        self.bytes = bytes
    }
}

/// Typed, validated search query produced by `SearchQueryParser` (`PID/TECHNICAL_DESIGN.md` section 6).
public struct SearchQuery: Sendable, Codable, Equatable {
    public let rawQuery: String
    public let terms: [String]
    public let phraseTerms: [String]
    public let typeFilter: String?
    public let folderFilter: String?
    public let afterDate: Date?
    public let beforeDate: Date?
    public let sizeFilter: SearchSizeFilter?
    public let tagFilter: String?
    public let sourceScope: SearchSourceScope
    public let sortOrder: SearchSortOrder
    public let limit: Int

    public init(
        rawQuery: String,
        terms: [String] = [],
        phraseTerms: [String] = [],
        typeFilter: String? = nil,
        folderFilter: String? = nil,
        afterDate: Date? = nil,
        beforeDate: Date? = nil,
        sizeFilter: SearchSizeFilter? = nil,
        tagFilter: String? = nil,
        sourceScope: SearchSourceScope = .all,
        sortOrder: SearchSortOrder = .relevance,
        limit: Int = 50
    ) {
        self.rawQuery = rawQuery
        self.terms = terms
        self.phraseTerms = phraseTerms
        self.typeFilter = typeFilter
        self.folderFilter = folderFilter
        self.afterDate = afterDate
        self.beforeDate = beforeDate
        self.sizeFilter = sizeFilter
        self.tagFilter = tagFilter
        self.sourceScope = sourceScope
        self.sortOrder = sortOrder
        self.limit = limit
    }

    public var hasTextQuery: Bool {
        !terms.isEmpty || !phraseTerms.isEmpty
    }

    public var hasAnyCriteria: Bool {
        hasTextQuery
            || typeFilter != nil
            || folderFilter != nil
            || afterDate != nil
            || beforeDate != nil
            || sizeFilter != nil
            || tagFilter != nil
            || sourceScope != .all
    }
}

/// Explains which indexed field produced a search match.
public enum SearchMatchSource: String, Sendable, Codable, Equatable {
    case filename
    case extractedText
    case ocrText
    case metadata
    case tag
}

/// Ranked file hit returned by deterministic FTS5 search.
public struct SearchResult: Sendable, Codable, Equatable, Identifiable {
    public let file: IndexedFile
    public let metadata: FileMetadataRecord?
    public let score: Double
    public let snippet: String?
    public let matchSource: SearchMatchSource
    public let matchedPageNumber: Int?
    public let matchedPageLabel: String?

    public var id: UUID {
        file.id
    }

    public init(
        file: IndexedFile,
        metadata: FileMetadataRecord?,
        score: Double,
        snippet: String? = nil,
        matchSource: SearchMatchSource,
        matchedPageNumber: Int? = nil,
        matchedPageLabel: String? = nil
    ) {
        self.file = file
        self.metadata = metadata
        self.score = score
        self.snippet = snippet
        self.matchSource = matchSource
        self.matchedPageNumber = matchedPageNumber
        self.matchedPageLabel = matchedPageLabel
    }
}

/// Search execution response shared across CLI, IPC, and GUI.
public struct SearchResponse: Sendable, Codable, Equatable {
    public let query: SearchQuery
    public let results: [SearchResult]
    public let totalMatchedCount: Int
    public let durationMilliseconds: Double

    public init(
        query: SearchQuery,
        results: [SearchResult],
        totalMatchedCount: Int,
        durationMilliseconds: Double
    ) {
        self.query = query
        self.results = results
        self.totalMatchedCount = totalMatchedCount
        self.durationMilliseconds = durationMilliseconds
    }
}

/// Persisted tag attached to an indexed file (`file_tags`).
public struct FileTagRecord: Sendable, Codable, Equatable, Identifiable {
    public let fileID: UUID
    public let tag: String
    public let source: String
    public let createdAt: Date

    public var id: String { "\(fileID.uuidString):\(tag)" }

    public init(
        fileID: UUID,
        tag: String,
        source: String = "manual",
        createdAt: Date = Date()
    ) {
        self.fileID = fileID
        self.tag = tag
        self.source = source
        self.createdAt = createdAt
    }
}

/// Aggregate tag usage summary across active indexed files.
public struct TagCountSummary: Sendable, Codable, Equatable, Identifiable {
    public let tag: String
    public let fileCount: Int

    public var id: String { tag }

    public init(tag: String, fileCount: Int) {
        self.tag = tag
        self.fileCount = fileCount
    }
}

/// Saved dynamic search filter pinned in the sidebar and CLI (`smart_collections`, M9).
public struct SmartCollection: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var symbolName: String
    public var rawQuery: String
    public var rootID: UUID?
    public var sortOrder: Int
    public var isBuiltIn: Bool
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        symbolName: String = "folder.badge.magnifyingglass",
        rawQuery: String,
        rootID: UUID? = nil,
        sortOrder: Int = 0,
        isBuiltIn: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.rawQuery = rawQuery
        self.rootID = rootID
        self.sortOrder = sortOrder
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Validated natural-language search interpretation produced by `SearchQueryInterpreter` (M9).
public struct InterpretedSearchQuery: Sendable, Codable, Equatable {
    public let originalPrompt: String
    public let translatedQueryString: String
    public let parsedQuery: SearchQuery
    public let explanation: String
    public let usedAppleFoundationModels: Bool

    public init(
        originalPrompt: String,
        translatedQueryString: String,
        parsedQuery: SearchQuery,
        explanation: String,
        usedAppleFoundationModels: Bool
    ) {
        self.originalPrompt = originalPrompt
        self.translatedQueryString = translatedQueryString
        self.parsedQuery = parsedQuery
        self.explanation = explanation
        self.usedAppleFoundationModels = usedAppleFoundationModels
    }
}
