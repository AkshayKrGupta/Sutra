import Foundation
import SutraConfiguration
import SutraCore
import SutraPersistence
import SutraSearch

/// Combined read snapshot hydrated from SQLite for the main application store.
struct AppStateSnapshot: Sendable {
    let health: IndexHealthSnapshot
    let roots: [ScanRoot]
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
            return AppStateSnapshot(
                health: health,
                roots: roots,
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
}
