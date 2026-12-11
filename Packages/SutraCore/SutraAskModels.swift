import Foundation

/// Page-aligned bounded excerpt stored in `content_chunks` (`M12`).
public struct ContentChunkRecord: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let fileID: UUID
    public let pageNumber: Int
    public let pageLabel: String?
    public let chunkIndex: Int
    public let sourceKind: ExtractedSourceKind
    public let text: String
    public let tokenCount: Int
    public let fileRevisionToken: String

    public init(
        id: UUID = UUID(),
        fileID: UUID,
        pageNumber: Int,
        pageLabel: String? = nil,
        chunkIndex: Int,
        sourceKind: ExtractedSourceKind,
        text: String,
        tokenCount: Int,
        fileRevisionToken: String
    ) {
        self.id = id
        self.fileID = fileID
        self.pageNumber = pageNumber
        self.pageLabel = pageLabel
        self.chunkIndex = chunkIndex
        self.sourceKind = sourceKind
        self.text = text
        self.tokenCount = tokenCount
        self.fileRevisionToken = fileRevisionToken
    }
}

/// Dense on-device semantic vector associated with a `ContentChunkRecord` (`M12`).
public struct ChunkEmbeddingRecord: Sendable, Equatable {
    public let chunkID: UUID
    public let modelID: String
    public let dimension: Int
    public let vector: [Float]

    public init(chunkID: UUID, modelID: String, vector: [Float]) {
        self.chunkID = chunkID
        self.modelID = modelID
        self.dimension = vector.count
        self.vector = vector
    }
}

/// Ranked passage returned by hybrid BM25 + semantic vector RRF retrieval (`M12`).
public struct RetrievedPassageChunk: Sendable, Codable, Equatable, Identifiable {
    public let chunkID: UUID
    public let fileID: UUID
    public let filename: String
    public let filePath: String
    public let pageNumber: Int
    public let pageLabel: String?
    public let sourceKind: ExtractedSourceKind
    public let excerpt: String
    public let hybridScore: Double
    public let bm25Rank: Int?
    public let semanticRank: Int?

    public var id: UUID { chunkID }

    public init(
        chunkID: UUID,
        fileID: UUID,
        filename: String,
        filePath: String,
        pageNumber: Int,
        pageLabel: String? = nil,
        sourceKind: ExtractedSourceKind,
        excerpt: String,
        hybridScore: Double,
        bm25Rank: Int? = nil,
        semanticRank: Int? = nil
    ) {
        self.chunkID = chunkID
        self.fileID = fileID
        self.filename = filename
        self.filePath = filePath
        self.pageNumber = pageNumber
        self.pageLabel = pageLabel
        self.sourceKind = sourceKind
        self.excerpt = excerpt
        self.hybridScore = hybridScore
        self.bm25Rank = bm25Rank
        self.semanticRank = semanticRank
    }
}

/// Verified provenance citation linking an answer back to an indexed file and page (`ADR-020`).
public struct GroundedCitation: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let fileID: UUID
    public let filename: String
    public let filePath: String
    public let pageNumber: Int
    public let pageLabel: String?
    public let quotedSpan: String
    public let isVerified: Bool

    public init(
        id: UUID = UUID(),
        fileID: UUID,
        filename: String,
        filePath: String,
        pageNumber: Int,
        pageLabel: String? = nil,
        quotedSpan: String,
        isVerified: Bool = true
    ) {
        self.id = id
        self.fileID = fileID
        self.filename = filename
        self.filePath = filePath
        self.pageNumber = pageNumber
        self.pageLabel = pageLabel
        self.quotedSpan = quotedSpan
        self.isVerified = isVerified
    }
}

/// Structured grounded answer produced for Ask My Files, Search Overlay `?`, and `sutra ask` (`M12`).
public struct AskAnswerResponse: Sendable, Codable, Equatable {
    public let question: String
    public let answerText: String
    public let citations: [GroundedCitation]
    public let passages: [RetrievedPassageChunk]
    public let usedAppleFoundationModels: Bool
    public let insufficientEvidence: Bool
    public let durationMilliseconds: Double
    public let filterSummary: String?

    public init(
        question: String,
        answerText: String,
        citations: [GroundedCitation] = [],
        passages: [RetrievedPassageChunk] = [],
        usedAppleFoundationModels: Bool = false,
        insufficientEvidence: Bool = false,
        durationMilliseconds: Double = 0,
        filterSummary: String? = nil
    ) {
        self.question = question
        self.answerText = answerText
        self.citations = citations
        self.passages = passages
        self.usedAppleFoundationModels = usedAppleFoundationModels
        self.insufficientEvidence = insufficientEvidence
        self.durationMilliseconds = durationMilliseconds
        self.filterSummary = filterSummary
    }
}

/// Single Q&A turn in the Ask My Files workspace (`M12`).
public struct AskConversationTurn: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let question: String
    public let response: AskAnswerResponse
    public let askedAt: Date

    public init(
        id: UUID = UUID(),
        question: String,
        response: AskAnswerResponse,
        askedAt: Date = Date()
    ) {
        self.id = id
        self.question = question
        self.response = response
        self.askedAt = askedAt
    }
}
