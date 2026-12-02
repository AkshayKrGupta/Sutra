import Foundation

/// Restricts where text terms are matched during search.
public enum SearchSourceScope: String, Sendable, Codable, Equatable, CaseIterable {
    case all
    case filename
    case content
    case ocr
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
