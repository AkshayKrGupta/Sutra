import Foundation
import SutraCore

/// Point-in-time index, extraction queue, and FTS5 counts shared by CLI diagnostics and GUI views.
public struct IndexHealthSnapshot: Sendable, Codable, Equatable {
    public let scanRootCount: Int
    public let activeFileCount: Int
    public let extractedContentCount: Int
    public let queuedJobCount: Int
    public let runningJobCount: Int
    public let completedJobCount: Int
    public let retryScheduledJobCount: Int
    public let failedJobCount: Int
    public let skippedJobCount: Int
    public let fts5Available: Bool
    public let indexedSearchDocumentCount: Int

    public init(
        scanRootCount: Int,
        activeFileCount: Int,
        extractedContentCount: Int,
        queuedJobCount: Int,
        runningJobCount: Int,
        completedJobCount: Int,
        retryScheduledJobCount: Int,
        failedJobCount: Int,
        skippedJobCount: Int,
        fts5Available: Bool,
        indexedSearchDocumentCount: Int
    ) {
        self.scanRootCount = scanRootCount
        self.activeFileCount = activeFileCount
        self.extractedContentCount = extractedContentCount
        self.queuedJobCount = queuedJobCount
        self.runningJobCount = runningJobCount
        self.completedJobCount = completedJobCount
        self.retryScheduledJobCount = retryScheduledJobCount
        self.failedJobCount = failedJobCount
        self.skippedJobCount = skippedJobCount
        self.fts5Available = fts5Available
        self.indexedSearchDocumentCount = indexedSearchDocumentCount
    }
}

/// Shared read-only repository for runtime diagnostics across the CLI, background helper, and GUI.
public enum IndexDiagnosticsRepository {
    /// Collects consistent database counts within a single read transaction snapshot.
    public static func fetchSnapshot(on conn: SQLiteConnection) throws -> IndexHealthSnapshot {
        let scanRootCount = try ScanRootRepository.count(on: conn)
        let activeFileCount = try IndexedFileRepository.count(status: .active, on: conn)
        let extractedContentCount = try FileContentRepository.count(on: conn)
        let queuedJobCount = try ProcessingJobRepository.count(status: .queued, on: conn)
        let runningJobCount = try ProcessingJobRepository.count(status: .running, on: conn)
        let completedJobCount = try ProcessingJobRepository.count(status: .completed, on: conn)
        let retryScheduledJobCount = try ProcessingJobRepository.count(
            status: .retryScheduled,
            on: conn
        )
        let failedJobCount = try ProcessingJobRepository.count(status: .failed, on: conn)
        let skippedJobCount = try ProcessingJobRepository.count(status: .skipped, on: conn)
        let fts5Available = try SearchIndexRepository.isFTS5Available(on: conn)
        let indexedSearchDocumentCount =
            fts5Available
            ? try SearchIndexRepository.indexedDocumentCount(on: conn)
            : 0

        return IndexHealthSnapshot(
            scanRootCount: scanRootCount,
            activeFileCount: activeFileCount,
            extractedContentCount: extractedContentCount,
            queuedJobCount: queuedJobCount,
            runningJobCount: runningJobCount,
            completedJobCount: completedJobCount,
            retryScheduledJobCount: retryScheduledJobCount,
            failedJobCount: failedJobCount,
            skippedJobCount: skippedJobCount,
            fts5Available: fts5Available,
            indexedSearchDocumentCount: indexedSearchDocumentCount
        )
    }
}
