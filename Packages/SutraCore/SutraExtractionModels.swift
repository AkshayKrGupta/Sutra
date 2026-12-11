import Foundation
import UniformTypeIdentifiers

/// Provenance kind for extracted document or OCR text.
public enum ExtractedSourceKind: String, Sendable, Codable, Equatable {
    case plainText
    case markdown
    case rtf
    case csv
    case json
    case pdfText
    case docx
    case xlsx
    case pptx
    case iwork
    case email
    case archiveTOC
    case ocrImage
    case ocrPDFPage
}

/// OCR quality level aligned with Apple Vision recognition modes.
public enum OCRRecognitionLevel: String, Sendable, Codable, Equatable {
    case fast
    case accurate
}

/// User and pipeline options governing extraction and OCR bounds.
public struct ExtractionOptions: Sendable, Equatable {
    public let maxFileSizeBytes: Int64
    public let maxArchiveExpandedBytes: Int64
    public let maxArchiveEntries: Int
    public let enableOCR: Bool
    public let ocrRecognitionLevel: OCRRecognitionLevel

    public init(
        maxFileSizeBytes: Int64 = 32 * 1024 * 1024,
        maxArchiveExpandedBytes: Int64 = 64 * 1024 * 1024,
        maxArchiveEntries: Int = 512,
        enableOCR: Bool = true,
        ocrRecognitionLevel: OCRRecognitionLevel = .accurate
    ) {
        self.maxFileSizeBytes = maxFileSizeBytes
        self.maxArchiveExpandedBytes = maxArchiveExpandedBytes
        self.maxArchiveEntries = maxArchiveEntries
        self.enableOCR = enableOCR
        self.ocrRecognitionLevel = ocrRecognitionLevel
    }
}

/// Page, slide, or sheet segment of extracted content.
public struct ExtractedPage: Sendable, Codable, Equatable {
    public let pageNumber: Int
    public let label: String?
    public let text: String
    public let sourceKind: ExtractedSourceKind
    public let recognitionLevel: String?
    public let detectedLanguage: String?

    public init(
        pageNumber: Int,
        label: String? = nil,
        text: String,
        sourceKind: ExtractedSourceKind,
        recognitionLevel: String? = nil,
        detectedLanguage: String? = nil
    ) {
        self.pageNumber = pageNumber
        self.label = label
        self.text = text
        self.sourceKind = sourceKind
        self.recognitionLevel = recognitionLevel
        self.detectedLanguage = detectedLanguage
    }
}

/// Structured output returned by a `FileContentExtractor`.
public struct ExtractedContent: Sendable, Codable, Equatable {
    public let fullText: String
    public let pages: [ExtractedPage]
    public let extractorID: String
    public let extractorVersion: String
    public let warnings: [String]

    public var characterCount: Int {
        fullText.count
    }

    public init(
        fullText: String,
        pages: [ExtractedPage],
        extractorID: String,
        extractorVersion: String,
        warnings: [String] = []
    ) {
        self.fullText = fullText
        self.pages = pages
        self.extractorID = extractorID
        self.extractorVersion = extractorVersion
        self.warnings = warnings
    }
}

/// Canonical extractor protocol (`PID/TECHNICAL_DESIGN.md` section 3).
public protocol FileContentExtractor: Sendable {
    var identifier: String { get }
    var version: String { get }
    func supports(_ type: UTType) -> Bool
    func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent
}

/// Persisted status of content extraction for a file.
public enum ContentExtractionStatus: String, Sendable, Codable, Equatable {
    case extracted
    case partial
    case skipped
    case failed
}

/// Persisted `file_content` record.
public struct FileContentRecord: Sendable, Codable, Equatable {
    public let fileID: UUID
    public let extractorID: String
    public let extractorVersion: String
    public let status: ContentExtractionStatus
    public let fullText: String
    public let pageCount: Int
    public let characterCount: Int
    public let warnings: [String]
    public let fileRevisionToken: String
    public let extractedAt: Date

    public init(
        fileID: UUID,
        extractorID: String,
        extractorVersion: String,
        status: ContentExtractionStatus,
        fullText: String,
        pageCount: Int,
        characterCount: Int,
        warnings: [String] = [],
        fileRevisionToken: String,
        extractedAt: Date = Date()
    ) {
        self.fileID = fileID
        self.extractorID = extractorID
        self.extractorVersion = extractorVersion
        self.status = status
        self.fullText = fullText
        self.pageCount = pageCount
        self.characterCount = characterCount
        self.warnings = warnings
        self.fileRevisionToken = fileRevisionToken
        self.extractedAt = extractedAt
    }
}

/// Persisted `file_pages` record.
public struct FilePageRecord: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let fileID: UUID
    public let pageNumber: Int
    public let label: String?
    public let sourceKind: ExtractedSourceKind
    public let text: String
    public let recognitionLevel: String?
    public let detectedLanguage: String?

    public init(
        id: UUID = UUID(),
        fileID: UUID,
        pageNumber: Int,
        label: String? = nil,
        sourceKind: ExtractedSourceKind,
        text: String,
        recognitionLevel: String? = nil,
        detectedLanguage: String? = nil
    ) {
        self.id = id
        self.fileID = fileID
        self.pageNumber = pageNumber
        self.label = label
        self.sourceKind = sourceKind
        self.text = text
        self.recognitionLevel = recognitionLevel
        self.detectedLanguage = detectedLanguage
    }
}

/// Joined view of an indexed file, metadata, extracted content/pages, tags, and cached insight.
public struct FileInspectionDetail: Sendable, Codable, Equatable {
    public let summary: IndexedFileSummary
    public let content: FileContentRecord?
    public let pages: [FilePageRecord]
    public let tags: [FileTagRecord]
    public let insight: FileInsightRecord?

    public init(
        summary: IndexedFileSummary,
        content: FileContentRecord?,
        pages: [FilePageRecord],
        tags: [FileTagRecord] = [],
        insight: FileInsightRecord? = nil
    ) {
        self.summary = summary
        self.content = content
        self.pages = pages
        self.tags = tags
        self.insight = insight
    }
}
