import Foundation
import UniformTypeIdentifiers

/// Shared file-type predicates used cleanly across Similarity, GUI icons, and Search.
public enum SutraFileTypeClassifier: Sendable {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp",
    ]

    public static func isImageFile(fileExtension: String, uti: String) -> Bool {
        if let utType = UTType(uti), utType.conforms(to: .image) {
            return true
        }
        return supportedImageExtensions.contains(fileExtension.lowercased())
    }
}

/// Access state of a user-selected scan root.
public enum RootAccessStatus: String, Sendable, Codable, Equatable {
    case accessible
    case permissionDenied
    case missing
    case unmounted
}

/// Wildcard and path-component exclusion pattern matcher for scan roots (M10).
public enum ScanRootExclusionMatcher: Sendable {
    public static let defaultPatterns: [String] = [
        ".git",
        "node_modules",
        ".venv",
        "DerivedData",
        "*.tmp",
    ]

    public static func normalizePatterns(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for entry in raw {
            var trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasSuffix("/") && trimmed.count > 1 {
                trimmed.removeLast()
            }
            while trimmed.hasPrefix("./") {
                trimmed.removeFirst(2)
            }
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static func isExcluded(
        path: String,
        underRootPath rootPath: String,
        patterns: [String]
    ) -> Bool {
        let normalizedPatterns = normalizePatterns(patterns)
        guard !normalizedPatterns.isEmpty else { return false }

        let relative: String
        if path == rootPath {
            return false
        } else if path.hasPrefix(rootPath + "/") {
            relative = String(path.dropFirst(rootPath.count + 1))
        } else {
            relative = path
        }
        guard !relative.isEmpty else { return false }

        let components = relative.split(separator: "/").map(String.init)
        return normalizedPatterns.contains { pattern in
            matches(pattern: pattern, relativePath: relative, components: components)
        }
    }

    private static func matches(
        pattern: String,
        relativePath: String,
        components: [String]
    ) -> Bool {
        if pattern.contains("/") {
            if relativePath == pattern || relativePath.hasPrefix(pattern + "/") {
                return true
            }
            return matchesGlob(pattern, relativePath)
        }
        return components.contains { component in
            component == pattern || matchesGlob(pattern, component)
        }
    }

    /// Iterative two-pointer glob matcher supporting `*` (zero or more chars) and `?` (single char).
    public static func matchesGlob(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern)
        let t = Array(text)
        var pi = 0
        var ti = 0
        var starIndex: Int?
        var matchIndex = 0

        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                pi += 1
                ti += 1
            } else if pi < p.count && p[pi] == "*" {
                starIndex = pi
                matchIndex = ti
                pi += 1
            } else if let s = starIndex {
                pi = s + 1
                matchIndex += 1
                ti = matchIndex
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }
}

/// A folder explicitly selected by the user for local indexing.
public struct ScanRoot: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let path: String
    public let displayName: String
    public let bookmarkData: Data?
    public let accessStatus: RootAccessStatus
    public let isPaused: Bool
    public let exclusionPatterns: [String]
    public let createdAt: Date
    public let updatedAt: Date
    public let lastScannedAt: Date?
    public let lastScanStatus: String?

    public init(
        id: UUID = UUID(),
        path: String,
        displayName: String,
        bookmarkData: Data? = nil,
        accessStatus: RootAccessStatus = .accessible,
        isPaused: Bool = false,
        exclusionPatterns: [String] = ScanRootExclusionMatcher.defaultPatterns,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastScannedAt: Date? = nil,
        lastScanStatus: String? = nil
    ) {
        self.id = id
        self.path = path
        self.displayName = displayName
        self.bookmarkData = bookmarkData
        self.accessStatus = accessStatus
        self.isPaused = isPaused
        self.exclusionPatterns = ScanRootExclusionMatcher.normalizePatterns(exclusionPatterns)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastScannedAt = lastScannedAt
        self.lastScanStatus = lastScanStatus
    }
}

/// Lifecycle state of an indexed file record.
public enum FileStatus: String, Sendable, Codable, Equatable {
    case active
    case missing
    case inaccessible
    case trashed
}

/// Stable file identity and revision attributes (`PID/ARCHITECTURE.md` section 7).
public struct FileIdentity: Sendable, Codable, Equatable {
    public let volumeIdentifier: String?
    public let resourceIdentifier: String?
    public let revisionToken: String

    public init(
        volumeIdentifier: String? = nil,
        resourceIdentifier: String? = nil,
        revisionToken: String
    ) {
        self.volumeIdentifier = volumeIdentifier
        self.resourceIdentifier = resourceIdentifier
        self.revisionToken = revisionToken
    }

    public var hasPersistentSystemIdentity: Bool {
        volumeIdentifier != nil && resourceIdentifier != nil
    }
}

/// Core indexed file record stored in SQLite.
public struct IndexedFile: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let rootID: UUID
    public let identity: FileIdentity
    public let path: String
    public let filename: String
    public let fileExtension: String
    public let uti: String
    public let sizeBytes: Int64
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let status: FileStatus
    public let lastSeenSessionID: UUID?
    public let indexedAt: Date
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        rootID: UUID,
        identity: FileIdentity,
        path: String,
        filename: String,
        fileExtension: String,
        uti: String,
        sizeBytes: Int64,
        createdAt: Date?,
        modifiedAt: Date?,
        status: FileStatus = .active,
        lastSeenSessionID: UUID? = nil,
        indexedAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.rootID = rootID
        self.identity = identity
        self.path = path
        self.filename = filename
        self.fileExtension = fileExtension
        self.uti = uti
        self.sizeBytes = sizeBytes
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.status = status
        self.lastSeenSessionID = lastSeenSessionID
        self.indexedAt = indexedAt
        self.updatedAt = updatedAt
    }
}

/// Extended filesystem metadata for an indexed file.
public struct FileMetadataRecord: Sendable, Codable, Equatable {
    public let fileID: UUID
    public let localizedKind: String?
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymbolicLink: Bool
    public let contentTypeDescription: String?

    public init(
        fileID: UUID,
        localizedKind: String? = nil,
        isDirectory: Bool = false,
        isPackage: Bool = false,
        isHidden: Bool = false,
        isSymbolicLink: Bool = false,
        contentTypeDescription: String? = nil
    ) {
        self.fileID = fileID
        self.localizedKind = localizedKind
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymbolicLink = isSymbolicLink
        self.contentTypeDescription = contentTypeDescription
    }
}

/// Joined view of an indexed file and its metadata for inspection surfaces.
public struct IndexedFileSummary: Sendable, Codable, Equatable, Identifiable {
    public let file: IndexedFile
    public let metadata: FileMetadataRecord?

    public var id: UUID {
        file.id
    }

    public init(file: IndexedFile, metadata: FileMetadataRecord?) {
        self.file = file
        self.metadata = metadata
    }
}

/// How a scan session was initiated.
public enum ScanTriggerKind: String, Sendable, Codable, Equatable {
    case manual
    case onboarding
    case reconciliation
    case fsevents
}

/// Lifecycle status of a scan session.
public enum ScanSessionStatus: String, Sendable, Codable, Equatable {
    case running
    case completed
    case failed
    case interrupted
    case cancelled
}

/// Durable record of a root scan pass.
public struct ScanSession: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let rootID: UUID?
    public let triggerKind: ScanTriggerKind
    public let status: ScanSessionStatus
    public let startedAt: Date
    public let finishedAt: Date?
    public let discoveredCount: Int
    public let addedCount: Int
    public let updatedCount: Int
    public let movedCount: Int
    public let deletedCount: Int
    public let inaccessibleCount: Int
    public let errorSummary: String?

    public init(
        id: UUID = UUID(),
        rootID: UUID?,
        triggerKind: ScanTriggerKind,
        status: ScanSessionStatus = .running,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        discoveredCount: Int = 0,
        addedCount: Int = 0,
        updatedCount: Int = 0,
        movedCount: Int = 0,
        deletedCount: Int = 0,
        inaccessibleCount: Int = 0,
        errorSummary: String? = nil
    ) {
        self.id = id
        self.rootID = rootID
        self.triggerKind = triggerKind
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.discoveredCount = discoveredCount
        self.addedCount = addedCount
        self.updatedCount = updatedCount
        self.movedCount = movedCount
        self.deletedCount = deletedCount
        self.inaccessibleCount = inaccessibleCount
        self.errorSummary = errorSummary
    }
}

/// Work types scheduled in the durable `processing_jobs` table.
public enum ProcessingJobType: String, Sendable, Codable, Equatable {
    case metadataIndex
    case textExtraction
    case ocr
    case hashing
    case aiClassification
}

/// Durable execution state for a processing job.
public enum ProcessingJobStatus: String, Sendable, Codable, Equatable {
    case queued
    case running
    case completed
    case failed
    case retryScheduled
    case skipped
}

/// Durable job record for downstream extraction, OCR, hashing, and optional AI stages.
public struct ProcessingJob: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let fileID: UUID
    public let jobType: ProcessingJobType
    public let priority: Int
    public let status: ProcessingJobStatus
    public let attemptCount: Int
    public let maxAttempts: Int
    public let nextRetryAt: Date?
    public let lastErrorCode: String?
    public let lastErrorDetail: String?
    public let fileRevisionToken: String
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        fileID: UUID,
        jobType: ProcessingJobType,
        priority: Int = 1,
        status: ProcessingJobStatus = .queued,
        attemptCount: Int = 0,
        maxAttempts: Int = 3,
        nextRetryAt: Date? = nil,
        lastErrorCode: String? = nil,
        lastErrorDetail: String? = nil,
        fileRevisionToken: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.fileID = fileID
        self.jobType = jobType
        self.priority = priority
        self.status = status
        self.attemptCount = attemptCount
        self.maxAttempts = maxAttempts
        self.nextRetryAt = nextRetryAt
        self.lastErrorCode = lastErrorCode
        self.lastErrorDetail = lastErrorDetail
        self.fileRevisionToken = fileRevisionToken
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
