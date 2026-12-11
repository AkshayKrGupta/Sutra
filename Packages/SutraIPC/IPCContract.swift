import Foundation
import SutraCore

/// Versioned IPC contract identifier shared across GUI, helper, and CLI.
public enum IPCContractVersion: Sendable {
    public static let current = 6
}

/// Explicit background helper registration and runtime state (`PID/ARCHITECTURE.md`).
public enum HelperRegistrationState: String, Sendable, Codable, Equatable {
    case enabled
    case registered
    case approved
    case running
    case unavailable
    case error
}

/// Versioned runtime status snapshot shared across XPC and CLI JSON output.
public struct RuntimeStatusSnapshot: Sendable, Codable, Equatable {
    public let schemaVersion: Int
    public let buildInfo: SutraBuildInfo
    public let helperState: HelperRegistrationState
    public let databasePath: String
    public let isIndexingPaused: Bool
    public let scanRootCount: Int
    public let indexedFileCount: Int

    public init(
        schemaVersion: Int = IPCContractVersion.current,
        buildInfo: SutraBuildInfo = .current,
        helperState: HelperRegistrationState,
        databasePath: String,
        isIndexingPaused: Bool = false,
        scanRootCount: Int = 0,
        indexedFileCount: Int = 0
    ) {
        self.schemaVersion = schemaVersion
        self.buildInfo = buildInfo
        self.helperState = helperState
        self.databasePath = databasePath
        self.isIndexingPaused = isIndexingPaused
        self.scanRootCount = scanRootCount
        self.indexedFileCount = indexedFileCount
    }
}

/// Typed, validated IPC requests.
///
/// Arbitrary SQL, arbitrary shell commands, and arbitrary filesystem mutations
/// are strictly prohibited across IPC (`PID/ADRs.md`, `PID/ARCHITECTURE.md`).
public enum IPCRequest: Sendable, Codable, Equatable {
    case getStatus
    case listScanRoots
    case addScanRoot(path: String)
    case removeScanRoot(rootID: UUID)
    case updateRootExclusions(rootID: UUID, patterns: [String])
    case startScan(rootID: UUID?)
    case pauseProcessing
    case resumeProcessing
    case search(SearchQuery)
    case readActivity(limit: Int)
    case moveToTrash(fileIDs: [UUID])
    case restoreOperation(operationID: UUID, allowCollisionRename: Bool)
    case retryFailedJobs
    case analyzeDuplicates(rootID: UUID?, forceRecompute: Bool)
    case analyzeOrganizer(rootID: UUID?)
    case applyOrganizerMoves(requests: [FileMoveRequest], collisionPolicy: MoveCollisionPolicy)
    case undoOperationBatch(batchID: UUID, allowCollisionRename: Bool)
    case addTag(fileID: UUID, tag: String, source: String)
    case removeTag(fileID: UUID, tag: String)
    case upsertSmartCollection(SmartCollection)
    case deleteSmartCollection(id: UUID)
}

/// Typed IPC response envelope.
public enum IPCResponse: Sendable, Codable, Equatable {
    case status(RuntimeStatusSnapshot)
    case scanRoots([ScanRoot])
    case searchResults(SearchResponse)
    case activity([ScanSession])
    case fileOperations([FileOperationJournalEntry])
    case duplicateReport(DuplicateAnalysisReport)
    case organizerProposal(FolderOrganizationProposal)
    case tags([FileTagRecord])
    case smartCollections([SmartCollection])
    case acknowledged(contractVersion: Int)
    case failure(code: SutraErrorCode, message: String)
}
