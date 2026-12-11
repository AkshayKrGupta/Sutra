import Foundation

/// Persisted cryptographic and perceptual visual signatures keyed by file revision token.
public struct FileHashRecord: Sendable, Codable, Equatable {
    public let fileID: UUID
    public let fileRevisionToken: String
    public let sizeBytes: Int64
    public let sha256Hex: String
    public let dHashHex: String?
    public let featurePrintData: Data?
    public let computedAt: Date

    public init(
        fileID: UUID,
        fileRevisionToken: String,
        sizeBytes: Int64,
        sha256Hex: String,
        dHashHex: String? = nil,
        featurePrintData: Data? = nil,
        computedAt: Date = Date()
    ) {
        self.fileID = fileID
        self.fileRevisionToken = fileRevisionToken
        self.sizeBytes = sizeBytes
        self.sha256Hex = sha256Hex
        self.dHashHex = dHashHex
        self.featurePrintData = featurePrintData
        self.computedAt = computedAt
    }
}

/// Distinct duplicate and similarity categories (`PID/TECHNICAL_DESIGN.md` section 9).
///
/// Similarity is never represented as proof that files are byte-identical.
public enum DuplicateMatchKind: String, Sendable, Codable, Equatable, CaseIterable {
    case exactDuplicate
    case nearDuplicate
    case visuallySimilar

    public var displayTitle: String {
        switch self {
        case .exactDuplicate:
            return "Exact Duplicates"
        case .nearDuplicate:
            return "Near-Duplicate Images"
        case .visuallySimilar:
            return "Visually Similar Images"
        }
    }
}

/// Member file inside a duplicate or visual-similarity cluster.
public struct DuplicateFileItem: Sendable, Codable, Equatable, Identifiable {
    public let file: IndexedFile
    public let isSuggestedKeep: Bool
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public var id: UUID {
        file.id
    }

    public var pixelCount: Int? {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        return pixelWidth * pixelHeight
    }

    public var formattedResolution: String? {
        guard let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    public init(
        file: IndexedFile,
        isSuggestedKeep: Bool = false,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.file = file
        self.isSuggestedKeep = isSuggestedKeep
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// Cluster of identical or visually similar files presented for explicit user review.
public struct DuplicateGroup: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let kind: DuplicateMatchKind
    public let sha256: String?
    public let similarityScore: Double?
    public let totalBytes: Int64
    public let potentialSavingsBytes: Int64
    public let items: [DuplicateFileItem]

    public init(
        id: UUID = UUID(),
        kind: DuplicateMatchKind,
        sha256: String? = nil,
        similarityScore: Double? = nil,
        totalBytes: Int64,
        potentialSavingsBytes: Int64,
        items: [DuplicateFileItem]
    ) {
        self.id = id
        self.kind = kind
        self.sha256 = sha256
        self.similarityScore = similarityScore
        self.totalBytes = totalBytes
        self.potentialSavingsBytes = potentialSavingsBytes
        self.items = items
    }
}

/// Complete duplicate and similar-image analysis output separated strictly by confidence tier.
public struct DuplicateAnalysisReport: Sendable, Codable, Equatable {
    public let exactGroups: [DuplicateGroup]
    public let nearDuplicateGroups: [DuplicateGroup]
    public let visuallySimilarGroups: [DuplicateGroup]
    public let hashedCandidateCount: Int
    public let imageCandidateCount: Int

    public init(
        exactGroups: [DuplicateGroup] = [],
        nearDuplicateGroups: [DuplicateGroup] = [],
        visuallySimilarGroups: [DuplicateGroup] = [],
        hashedCandidateCount: Int = 0,
        imageCandidateCount: Int = 0
    ) {
        self.exactGroups = exactGroups
        self.nearDuplicateGroups = nearDuplicateGroups
        self.visuallySimilarGroups = visuallySimilarGroups
        self.hashedCandidateCount = hashedCandidateCount
        self.imageCandidateCount = imageCandidateCount
    }
}

/// Extension breakdown row for folder analysis.
public struct TypeBucketSummary: Sendable, Codable, Equatable, Identifiable {
    public let extensionName: String
    public let fileCount: Int
    public let totalBytes: Int64

    public var id: String {
        extensionName
    }

    public init(extensionName: String, fileCount: Int, totalBytes: Int64) {
        self.extensionName = extensionName
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// Semantic category summary produced during Organizer analysis.
public struct OrganizerCategoryBucket: Sendable, Codable, Equatable, Identifiable {
    public let category: String
    public let fileCount: Int
    public let totalBytes: Int64

    public var id: String {
        category
    }

    public init(category: String, fileCount: Int, totalBytes: Int64) {
        self.category = category
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// Conflict-handling strategy when applying Folder Organizer moves (M10).
public enum MoveCollisionPolicy: String, Sendable, Codable, Equatable, CaseIterable, Identifiable {
    case skip
    case renameWithSuffix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .skip: "Skip Existing"
        case .renameWithSuffix: "Rename With Suffix"
        }
    }
}

/// Requested file relocation inside a registered `ScanRoot` (M10).
public struct FileMoveRequest: Sendable, Codable, Equatable, Identifiable {
    public let fileID: UUID
    public let destinationPath: String

    public var id: UUID { fileID }

    public init(fileID: UUID, destinationPath: String) {
        self.fileID = fileID
        self.destinationPath = destinationPath
    }
}

/// Non-autonomous, review-only move suggestion generated by Organizer analysis (`ADR-005`).
public struct ProposedFileMove: Sendable, Codable, Equatable, Identifiable {
    public let fileID: UUID
    public let filename: String
    public let sourcePath: String
    public let proposedCategory: String
    public let proposedDestinationPath: String
    public let reason: String
    public let insightSummary: String?
    public let isAlreadyOrganized: Bool

    public var id: UUID {
        fileID
    }

    public init(
        fileID: UUID,
        filename: String,
        sourcePath: String,
        proposedCategory: String,
        proposedDestinationPath: String,
        reason: String,
        insightSummary: String? = nil,
        isAlreadyOrganized: Bool = false
    ) {
        self.fileID = fileID
        self.filename = filename
        self.sourcePath = sourcePath
        self.proposedCategory = proposedCategory
        self.proposedDestinationPath = proposedDestinationPath
        self.reason = reason
        self.insightSummary = insightSummary
        self.isAlreadyOrganized = isAlreadyOrganized
    }
}

/// Complete folder analysis and proposal payload (`PID/PRODUCT_SPEC.md` section 6.3).
public struct FolderOrganizationProposal: Sendable, Codable, Equatable {
    public let rootID: UUID?
    public let rootPath: String
    public let totalFiles: Int
    public let totalBytes: Int64
    public let typeDistribution: [TypeBucketSummary]
    public let largeFiles: [IndexedFile]
    public let duplicateFileCount: Int
    public let duplicateReclaimableBytes: Int64
    public let suggestedCategories: [OrganizerCategoryBucket]
    public let proposedMoves: [ProposedFileMove]
    public let providerDescription: String
    public let generatedAt: Date

    public init(
        rootID: UUID? = nil,
        rootPath: String,
        totalFiles: Int,
        totalBytes: Int64,
        typeDistribution: [TypeBucketSummary],
        largeFiles: [IndexedFile],
        duplicateFileCount: Int,
        duplicateReclaimableBytes: Int64,
        suggestedCategories: [OrganizerCategoryBucket],
        proposedMoves: [ProposedFileMove],
        providerDescription: String,
        generatedAt: Date = Date()
    ) {
        self.rootID = rootID
        self.rootPath = rootPath
        self.totalFiles = totalFiles
        self.totalBytes = totalBytes
        self.typeDistribution = typeDistribution
        self.largeFiles = largeFiles
        self.duplicateFileCount = duplicateFileCount
        self.duplicateReclaimableBytes = duplicateReclaimableBytes
        self.suggestedCategories = suggestedCategories
        self.proposedMoves = proposedMoves
        self.providerDescription = providerDescription
        self.generatedAt = generatedAt
    }
}

/// Classification, summary, and suggested tags stored per file revision.
public struct FileInsightRecord: Sendable, Codable, Equatable {
    public let fileID: UUID
    public let category: String
    public let summary: String
    public let suggestedTags: [String]
    public let providerKind: String
    public let fileRevisionToken: String
    public let generatedAt: Date

    public init(
        fileID: UUID,
        category: String,
        summary: String,
        suggestedTags: [String],
        providerKind: String,
        fileRevisionToken: String,
        generatedAt: Date = Date()
    ) {
        self.fileID = fileID
        self.category = category
        self.summary = summary
        self.suggestedTags = suggestedTags
        self.providerKind = providerKind
        self.fileRevisionToken = fileRevisionToken
        self.generatedAt = generatedAt
    }
}

/// Supported controlled filesystem operation types recorded in the journal.
public enum FileOperationKind: String, Sendable, Codable, Equatable {
    case moveToTrash
    case restoreFromTrash
    case move
    case undoMove
}

/// Durable execution state of a controlled file operation.
public enum FileOperationStatus: String, Sendable, Codable, Equatable {
    case completed
    case restored
    case failed
    case conflict
}

/// Durable journal record enabling Trash audit and restore/undo (`PID/TECHNICAL_DESIGN.md` section 10).
public struct FileOperationJournalEntry: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let batchID: UUID
    public let operationKind: FileOperationKind
    public let fileID: UUID?
    public let filename: String
    public let sourcePath: String
    public let destinationPath: String?
    public let trashURLString: String?
    public let expectedRevisionToken: String
    public let status: FileOperationStatus
    public let errorDetail: String?
    public let createdAt: Date
    public let completedAt: Date?

    public init(
        id: UUID = UUID(),
        batchID: UUID = UUID(),
        operationKind: FileOperationKind,
        fileID: UUID?,
        filename: String,
        sourcePath: String,
        destinationPath: String? = nil,
        trashURLString: String? = nil,
        expectedRevisionToken: String,
        status: FileOperationStatus,
        errorDetail: String? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.batchID = batchID
        self.operationKind = operationKind
        self.fileID = fileID
        self.filename = filename
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.trashURLString = trashURLString
        self.expectedRevisionToken = expectedRevisionToken
        self.status = status
        self.errorDetail = errorDetail
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}
