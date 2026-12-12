import Foundation
import SutraConfiguration
import SutraCore
import SutraPersistence
import SutraSearch

/// Per-root storage and extraction coverage totals hydrated from SQLite.
struct RootMetricsSummary: Sendable, Equatable {
    let activeFileCount: Int
    let totalBytes: Int64
    let extractedCount: Int
    let pendingJobCount: Int

    init(
        activeFileCount: Int,
        totalBytes: Int64,
        extractedCount: Int,
        pendingJobCount: Int = 0
    ) {
        self.activeFileCount = activeFileCount
        self.totalBytes = totalBytes
        self.extractedCount = extractedCount
        self.pendingJobCount = pendingJobCount
    }

    var coveragePercent: Int {
        guard activeFileCount > 0 else { return 0 }
        return Int((Double(extractedCount) / Double(activeFileCount) * 100.0).rounded())
    }

    var isPreparing: Bool {
        pendingJobCount > 0
    }
}

/// Combined read snapshot hydrated from SQLite for the main application store.
struct AppStateSnapshot: Sendable {
    let health: IndexHealthSnapshot
    let roots: [ScanRoot]
    let rootMetricsByID: [UUID: RootMetricsSummary]
    let issues: [ProcessingJob]
    let issueFiles: [UUID: IndexedFile]
    let files: [IndexedFileSummary]
    let sessions: [ScanSession]
    let journal: [FileOperationJournalEntry]
    let smartCollections: [SmartCollection]
    let topTags: [TagCountSummary]
    let topExtensions: [String]
}

/// Shared database, error recording, and status-banner host interface for feature coordinators.
@MainActor
protocol AppCoordinatorHost: AnyObject {
    var storagePaths: SutraStoragePaths { get }
    var statusMessage: String? { get set }
    var errorMessage: String? { get set }

    func recordError(_ error: Error, fallbackCode: SutraErrorCode, fallbackMessage: String)
    func refreshFromDatabase(fallbackMessage: String) async
    func refreshAllState(using db: SutraDatabase) async throws
    func clearLoadedState()
}

/// Shared non-actor database opening utilities used across app coordinators.
enum AppDatabaseSupport {
    static func databaseExists(at storagePaths: SutraStoragePaths) -> Bool {
        FileManager.default.fileExists(
            atPath: storagePaths.databaseFileURL.path(percentEncoded: false)
        )
    }

    static func openReadOnlyIfPresent(
        storagePaths: SutraStoragePaths
    ) throws -> SutraDatabase? {
        guard databaseExists(at: storagePaths) else {
            return nil
        }
        return try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
    }

    nonisolated static func readOnly<T: Sendable>(
        storagePaths: SutraStoragePaths,
        _ work: @Sendable @escaping (SQLiteConnection) throws -> T
    ) async throws -> T? {
        try await withReadOnlyDatabase(storagePaths: storagePaths) { db in
            try await db.read { conn in
                try work(conn)
            }
        }
    }

    nonisolated static func withReadOnlyDatabase<T: Sendable>(
        storagePaths: SutraStoragePaths,
        _ body: @Sendable @escaping (SutraDatabase) async throws -> T
    ) async throws -> T? {
        try await Task.detached(priority: .userInitiated) {
            guard databaseExists(at: storagePaths) else {
                return nil
            }
            let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
            return try await body(db)
        }.value
    }

    static func withWriterDatabase<T>(
        storagePaths: SutraStoragePaths,
        _ body: @Sendable (SutraDatabase) async throws -> T
    ) async throws -> T {
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        return try await body(db)
    }

    static func loadStateSnapshot(
        using db: SutraDatabase,
        storagePaths: SutraStoragePaths,
        rootFilter: UUID?,
        statusFilter: FileStatus?
    ) async throws -> AppStateSnapshot {
        let initial = try await db.read { conn in
            let health = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
            let roots = try ScanRootRepository.listAll(on: conn)
            let issues = try ProcessingJobRepository.listJobs(
                statuses: [.failed, .retryScheduled, .skipped],
                limit: 50,
                on: conn
            )
            let issueFiles = try IndexedFileRepository.findByFileIDs(
                issues.map(\.fileID),
                on: conn
            )
            let files = try IndexedFileRepository.listSummaries(
                rootID: rootFilter,
                status: statusFilter,
                limit: 501,
                offset: 0,
                on: conn
            )
            let sessions = try ScanSessionRepository.listRecent(limit: 25, on: conn)
            let journal = try FileOperationJournalRepository.listRecent(limit: 50, on: conn)
            let smartCollections = try SmartCollectionRepository.listAll(on: conn)
            let topTags = try SearchIndexRepository.listAllTagsWithCounts(limit: 12, on: conn)
            let topExtensions = try SearchIndexRepository.topFileExtensions(limit: 6, on: conn)
            let rootMetricsByID = try loadRootMetricsByID(on: conn)
            return AppStateSnapshot(
                health: health,
                roots: roots,
                rootMetricsByID: rootMetricsByID,
                issues: issues,
                issueFiles: issueFiles,
                files: files,
                sessions: sessions,
                journal: journal,
                smartCollections: smartCollections,
                topTags: topTags,
                topExtensions: topExtensions
            )
        }

        if initial.smartCollections.isEmpty,
            databaseExists(at: storagePaths),
            let seeded = try? await withWriterDatabase(
                storagePaths: storagePaths,
                { writerDB in
                    try await SearchService().listSmartCollections(
                        seedDefaultsIfNeeded: true,
                        in: writerDB
                    )
                }),
            !seeded.isEmpty
        {
            return AppStateSnapshot(
                health: initial.health,
                roots: initial.roots,
                rootMetricsByID: initial.rootMetricsByID,
                issues: initial.issues,
                issueFiles: initial.issueFiles,
                files: initial.files,
                sessions: initial.sessions,
                journal: initial.journal,
                smartCollections: seeded,
                topTags: initial.topTags,
                topExtensions: initial.topExtensions
            )
        }
        return initial
    }

    static func resetLocalIndexData(
        storagePaths: SutraStoragePaths,
        includePreferences: Bool
    ) throws -> String {
        let report = try SutraLocalDataMaintenance.resetLocalData(
            storagePaths: storagePaths,
            includePreferences: includePreferences,
            apply: true
        )
        return report.removedPaths.isEmpty
            ? "Local Sutra index was already empty."
            : "Cleared Sutra local index and caches. Original user files were not touched."
    }

    private static func loadRootMetricsByID(
        on conn: SQLiteConnection
    ) throws -> [UUID: RootMetricsSummary] {
        let pendingStmt = try conn.prepare(
            """
            SELECT f.root_id, COUNT(*)
            FROM processing_jobs pj
            JOIN files f ON f.id = pj.file_id
            WHERE pj.status IN ('queued', 'running', 'retry_scheduled')
              AND f.status = 'active'
            GROUP BY f.root_id;
            """
        )
        var pendingByRoot: [UUID: Int] = [:]
        while try pendingStmt.step() {
            guard let idText = pendingStmt.columnText(0), let id = UUID(uuidString: idText) else {
                continue
            }
            pendingByRoot[id] = pendingStmt.columnInt(1) ?? 0
        }

        let stmt = try conn.prepare(
            """
            SELECT f.root_id,
                   COUNT(*),
                   COALESCE(SUM(f.size_bytes), 0),
                   COALESCE(SUM(CASE WHEN fc.file_id IS NOT NULL THEN 1 ELSE 0 END), 0)
            FROM files f
            LEFT JOIN file_content fc
                ON fc.file_id = f.id AND fc.status IN ('extracted', 'partial')
            WHERE f.status = 'active'
            GROUP BY f.root_id;
            """
        )
        var metrics: [UUID: RootMetricsSummary] = [:]
        while try stmt.step() {
            guard let idText = stmt.columnText(0), let id = UUID(uuidString: idText) else {
                continue
            }
            metrics[id] = RootMetricsSummary(
                activeFileCount: stmt.columnInt(1) ?? 0,
                totalBytes: stmt.columnInt64(2) ?? 0,
                extractedCount: stmt.columnInt(3) ?? 0,
                pendingJobCount: pendingByRoot[id] ?? 0
            )
        }
        return metrics
    }
}
